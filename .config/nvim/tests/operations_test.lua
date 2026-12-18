local api, uv = vim.api, vim.uv
local ok, ops = pcall(require, "config.explorer.operations")
if not ok then
  io.stderr:write("FAIL - Explorer file operations are unavailable\n")
  vim.cmd("cquit 1")
end
local base = assert(uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/operations"
vim.fn.mkdir(base, "p")
local passed, failed, serial = 0, 0, 0
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb")); f:write(text); f:close()
end
local function read(path)
  local f = assert(io.open(path, "rb")); local text = f:read("*a"); f:close(); return text
end
local function buffer(path, changed)
  local b = vim.fn.bufadd(path); vim.fn.bufload(b)
  if changed then api.nvim_buf_set_lines(b, 0, -1, false, { changed }) end
  return b
end
local function test(name, fn)
  serial = serial + 1
  local dir = base .. "/case-" .. serial
  vim.fn.mkdir(dir, "p")
  local success, err = xpcall(function() fn(dir) end, debug.traceback)
  if success then passed = passed + 1; print("ok - " .. name)
  else failed = failed + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_valid(b) and api.nvim_buf_get_name(b):sub(1, #base) == base then
      api.nvim_buf_delete(b, { force = true })
    end
  end
end

test("create handles literal names and never replaces an existing file or open buffer", function(dir)
  local file = dir .. "/日本語 '$HOME % :\tline\nfile.txt"
  assert(ops.create(file, "file"))
  assert(read(file) == "")
  write(file, "keep\n")
  local result = ops.create(file, "file")
  assert(not result and read(file) == "keep\n")
  assert(ops.create(dir .. "/folder", "directory"))
  assert(uv.fs_stat(dir .. "/folder").type == "directory")
  local b = buffer(dir .. "/unsaved.txt", "unsaved text")
  assert(not ops.create(dir .. "/unsaved.txt", "file"))
  assert(vim.bo[b].modified and not uv.fs_stat(dir .. "/unsaved.txt"))
end)

for _, operation in ipairs({ "move", "copy", "create" }) do
  test(operation .. " refuses a case-equivalent unsaved destination buffer on macOS", function(dir)
    if uv.os_uname().sysname ~= "Darwin" then return end
    local src, dst = dir .. "/source", dir .. "/destination"
    if operation ~= "create" then write(src, "source\n") end
    local b = buffer(dir .. "/Destination", "unsaved destination")
    local result
    if operation == "create" then result = ops.create(dst, "file") else result = ops[operation](src, dst) end
    assert(not result, "operation occupied an existing buffer's case-equivalent path")
    assert(not uv.fs_stat(dst) and vim.bo[b].modified)
    assert(api.nvim_buf_get_lines(b, 0, -1, false)[1] == "unsaved destination")
    if operation ~= "create" then assert(read(src) == "source\n") end
  end)
  test(operation .. " refuses case-equivalent unsaved descendant buffers on macOS", function(dir)
    if uv.os_uname().sysname ~= "Darwin" then return end
    local src, dst = dir .. "/source", dir .. "/destination"
    if operation ~= "create" then write(src .. "/file", "source\n") end
    local b = buffer(dir .. "/Destination/nested/file", "unsaved descendant")
    local result
    if operation == "create" then result = ops.create(dst, "directory") else result = ops[operation](src, dst) end
    assert(not result and not uv.fs_stat(dst), "destination descendant was not protected")
    assert(vim.bo[b].modified and api.nvim_buf_get_lines(b, 0, -1, false)[1] == "unsaved descendant")
    if operation ~= "create" then assert(read(src .. "/file") == "source\n") end
  end)
end

test("Unicode-normalized unsaved destination aliases remain protected on macOS", function(dir)
  if uv.os_uname().sysname ~= "Darwin" then return end
  local src, dst = dir .. "/source", dir .. "/caf\195\169"
  write(src, "source\n")
  local b = buffer(dir .. "/cafe\204\129", "unsaved normalized alias")
  assert(not ops.move(src, dst), "normalization-equivalent buffer was not protected")
  assert(read(src) == "source\n" and not uv.fs_stat(dst) and vim.bo[b].modified)
end)

test("destination buffers through an existing parent symlink remain protected", function(dir)
  vim.fn.mkdir(dir .. "/target", "p")
  assert(uv.fs_symlink(dir .. "/target", dir .. "/alias"))
  write(dir .. "/source", "source\n")
  local b = buffer(dir .. "/alias/destination/nested/file", "unsaved alias descendant")
  assert(not ops.move(dir .. "/source", dir .. "/target/destination"))
  assert(read(dir .. "/source") == "source\n" and not uv.fs_stat(dir .. "/target/destination") and vim.bo[b].modified)
end)

for _, suffix in ipairs({ "/new-file", "/missing/nested/new-file" }) do
  test("source parent aliases remap unsaved nonexistent descendants " .. suffix, function(dir)
    vim.fn.mkdir(dir .. "/real/old", "p")
    assert(uv.fs_symlink(dir .. "/real", dir .. "/alias"))
    local b = buffer(dir .. "/real/old" .. suffix, "unsaved source descendant")
    assert(not uv.fs_stat(dir .. "/real/old" .. suffix))
    local result, err = ops.move(dir .. "/alias/old", dir .. "/alias/new")
    assert(result, err)
    assert(api.nvim_buf_get_name(b) == dir .. "/real/new" .. suffix, "buffer retained the removed ancestor")
    assert(vim.bo[b].modified and api.nvim_buf_get_lines(b, 0, -1, false)[1] == "unsaved source descendant")
    assert(not uv.fs_stat(dir .. "/real/old") and not uv.fs_stat(dir .. "/real/new" .. suffix))
    vim.fn.mkdir(vim.fs.dirname(dir .. "/real/new" .. suffix), "p")
    api.nvim_buf_call(b, function() vim.cmd.write() end)
    assert(read(dir .. "/real/new" .. suffix) == "unsaved source descendant\n")
  end)
  test("source parent aliases cannot trash unsaved nonexistent descendants " .. suffix, function(dir)
    vim.fn.mkdir(dir .. "/real/old", "p")
    assert(uv.fs_symlink(dir .. "/real", dir .. "/alias"))
    local b = buffer(dir .. "/real/old" .. suffix, "unsaved source descendant")
    local result = ops.trash(dir .. "/alias/old")
    assert(not result, "trash ignored an unsaved descendant through a parent alias")
    assert(uv.fs_stat(dir .. "/real/old") and vim.bo[b].modified)
    assert(api.nvim_buf_get_name(b) == dir .. "/real/old" .. suffix)
    assert(api.nvim_buf_get_lines(b, 0, -1, false)[1] == "unsaved source descendant")
  end)
end

test("case-only symlink rename preserves the unmodified target buffer", function(dir)
  if uv.os_uname().sysname ~= "Darwin" then return end
  write(dir .. "/target", "target bytes\n")
  assert(uv.fs_symlink("target", dir .. "/link"))
  local b = buffer(dir .. "/target")
  local result, err = ops.move(dir .. "/link", dir .. "/LINK")
  assert(result, err)
  assert(uv.fs_lstat(dir .. "/LINK").type == "link" and uv.fs_readlink(dir .. "/LINK") == "target")
  assert(api.nvim_buf_get_name(b) == dir .. "/target" and not vim.bo[b].modified)
  assert(read(dir .. "/target") == "target bytes\n")
end)

test("unavailable safe path comparison refuses mutation instead of guessing", function(dir)
  local native = require("config.explorer.native")
  local original = native.path_key
  write(dir .. "/source", "source\n")
  native.path_key = function() return nil, "injected unavailable path comparison" end
  local success, result, err = pcall(ops.move, dir .. "/source", dir .. "/destination")
  native.path_key = original
  assert(success and not result and err:find("unavailable path comparison", 1, true))
  assert(read(dir .. "/source") == "source\n" and not uv.fs_stat(dir .. "/destination"))
end)

test("copy preserves directory contents and symlinks without following their targets", function(dir)
  write(dir .. "/source/nested/data", "exact bytes\0\255\n")
  write(dir .. "/outside", "outside\n")
  assert(uv.fs_symlink("../../outside", dir .. "/source/nested/link"))
  assert(uv.fs_symlink("missing", dir .. "/source/broken"))
  assert(ops.copy(dir .. "/source", dir .. "/copy"))
  assert(read(dir .. "/copy/nested/data") == "exact bytes\0\255\n")
  assert(uv.fs_lstat(dir .. "/copy/nested/link").type == "link")
  assert(uv.fs_readlink(dir .. "/copy/nested/link") == "../../outside")
  assert(uv.fs_lstat(dir .. "/copy/broken").type == "link")
  assert(read(dir .. "/outside") == "outside\n" and uv.fs_stat(dir .. "/source"))
end)

test("copy refuses destination collisions and descendants including symlink aliases", function(dir)
  write(dir .. "/source/file", "source\n")
  write(dir .. "/destination", "keep\n")
  assert(not ops.copy(dir .. "/source/file", dir .. "/destination"))
  assert(read(dir .. "/destination") == "keep\n")
  assert(not ops.copy(dir .. "/source", dir .. "/source/copy"))
  assert(uv.fs_symlink(dir .. "/source", dir .. "/alias"))
  assert(not ops.copy(dir .. "/source", dir .. "/alias/copy"))
  assert(not uv.fs_lstat(dir .. "/source/copy"))
end)

test("a destination created during move is never overwritten", function(dir)
  local src, dst = dir .. "/source", dir .. "/destination"
  write(src, "source\n")
  local original, injected = uv.fs_lstat, false
  uv.fs_lstat = function(path, ...)
    local value, err, code = original(path, ...)
    if path == dst and not injected then injected = true; write(dst, "arrived later\n") end
    return value, err, code
  end
  local success, result = pcall(ops.move, src, dst)
  uv.fs_lstat = original
  assert(success and injected and not result)
  assert(read(src) == "source\n" and read(dst) == "arrived later\n")
end)

test("rename preserves unsaved edits and changes the path used by the next save", function(dir)
  local src, dst = dir .. "/before.txt", dir .. "/after.txt"
  write(src, "disk\n")
  local b = buffer(src, "unsaved")
  assert(ops.move(src, dst))
  assert(not uv.fs_stat(src) and read(dst) == "disk\n")
  assert(api.nvim_buf_get_name(b) == dst and vim.bo[b].modified)
  assert(api.nvim_buf_get_lines(b, 0, -1, false)[1] == "unsaved")
  api.nvim_buf_call(b, function() vim.cmd.write() end)
  assert(read(dst) == "unsaved\n" and not uv.fs_stat(src))
end)

test("directory rename updates every descendant buffer across tabs", function(dir)
  write(dir .. "/old/a", "a\n"); write(dir .. "/old/nested/b", "b\n")
  local a = buffer(dir .. "/old/a", "unsaved a")
  local b = buffer(dir .. "/old/nested/b", "unsaved b")
  api.nvim_set_current_buf(a); vim.cmd.tabnew(); api.nvim_set_current_buf(b)
  assert(ops.move(dir .. "/old", dir .. "/new"))
  assert(api.nvim_buf_get_name(a) == dir .. "/new/a" and vim.bo[a].modified)
  assert(api.nvim_buf_get_name(b) == dir .. "/new/nested/b" and vim.bo[b].modified)
  assert(read(dir .. "/new/nested/b") == "b\n")
  vim.cmd("tabclose!")
end)

test("move rejects open destination buffers without changing the filesystem", function(dir)
  write(dir .. "/source", "source\n")
  local b = buffer(dir .. "/destination", "destination unsaved")
  assert(not ops.move(dir .. "/source", dir .. "/destination"))
  assert(read(dir .. "/source") == "source\n" and not uv.fs_stat(dir .. "/destination"))
  assert(vim.bo[b].modified)
end)

test("case-only rename works while hardlinked destinations stay protected", function(dir)
  write(dir .. "/lower.txt", "case\n")
  local b = buffer(dir .. "/lower.txt", "unsaved case")
  assert(ops.move(dir .. "/lower.txt", dir .. "/LOWER.txt"))
  assert(api.nvim_buf_get_name(b) == dir .. "/LOWER.txt" and vim.bo[b].modified)
  local names, handle = {}, assert(uv.fs_scandir(dir))
  while true do local name = uv.fs_scandir_next(handle); if not name then break end; names[name] = true end
  assert(names["LOWER.txt"] and not names["lower.txt"])
  assert(uv.fs_link(dir .. "/LOWER.txt", dir .. "/hardlink"))
  assert(not ops.move(dir .. "/LOWER.txt", dir .. "/hardlink"))
  assert(read(dir .. "/hardlink") == "case\n")
end)

test("moving a symlink changes the link and never renames its target", function(dir)
  write(dir .. "/target/data", "target\n")
  assert(uv.fs_symlink(dir .. "/target", dir .. "/link"))
  local b = buffer(dir .. "/target/data", "target edits")
  assert(ops.move(dir .. "/link", dir .. "/renamed"))
  assert(uv.fs_lstat(dir .. "/renamed").type == "link")
  assert(read(dir .. "/target/data") == "target\n")
  assert(api.nvim_buf_get_name(b) == dir .. "/target/data" and vim.bo[b].modified)
end)

test("trash blocks modified descendant buffers and preserves both disk and edits", function(dir)
  write(dir .. "/folder/file", "disk\n")
  local b = buffer(dir .. "/folder/file", "unsaved")
  assert(not ops.trash(dir .. "/folder"))
  assert(read(dir .. "/folder/file") == "disk\n" and vim.bo[b].modified)
end)

test("failed trash removes only its own metadata when the item never moved", function(dir)
  local src = dir .. "/source"
  write(src, "original\n")
  local move, entry = ops.move
  ops.move = function(_, dst)
    entry = vim.fs.dirname(dst)
    write(entry .. "/unrelated", "keep\n")
    return nil, "injected move failure"
  end
  local result, err = ops.trash(src)
  ops.move = move
  assert(not result and err:find("injected move failure", 1, true))
  assert(read(src) == "original\n" and read(entry .. "/unrelated") == "keep\n")
  assert(not uv.fs_lstat(entry .. "/record.json"))
end)

test("a failed rollback leaves its trash item recoverable", function(dir)
  local src = dir .. "/source"
  write(src, "recover\n")
  local move, entry = ops.move
  ops.move = function(from, dst)
    entry = vim.fs.dirname(dst)
    assert(uv.fs_rename(from, dst))
    return nil, "injected rollback failure"
  end
  local result, err = ops.trash(src)
  ops.move = move
  assert(not result and err:find("injected rollback failure", 1, true))
  assert(ops.restore(vim.fs.basename(entry)))
  assert(read(src) == "recover\n" and not uv.fs_lstat(entry))
end)

test("trash and persistent restore recover directories without overwriting replacements", function(dir)
  local original = dir .. "/to delete 日本語"
  write(original .. "/nested/file", "recover me\n")
  local item = assert(ops.trash(original))
  assert(not uv.fs_lstat(original))
  local entries = ops.trash_entries()
  local found
  for _, entry in ipairs(entries) do if entry.id == item.id then found = entry end end
  assert(found and found.original == original)
  write(original .. "/replacement", "keep replacement\n")
  assert(not ops.restore(item.id))
  assert(read(original .. "/replacement") == "keep replacement\n")
  assert(uv.fs_unlink(original .. "/replacement")); assert(uv.fs_rmdir(original))
  package.loaded["config.explorer.operations"] = nil
  ops = require("config.explorer.operations")
  assert(ops.restore(item.id))
  assert(read(original .. "/nested/file") == "recover me\n")
  assert(not ops.restore(item.id))
end)

test("trashing a directory symlink leaves target files and buffers intact", function(dir)
  write(dir .. "/target/data", "safe\n")
  local b = buffer(dir .. "/target/data", "unsaved target")
  assert(uv.fs_symlink(dir .. "/target", dir .. "/link"))
  local item = assert(ops.trash(dir .. "/link"))
  assert(read(dir .. "/target/data") == "safe\n" and vim.bo[b].modified)
  assert(ops.restore(item.id))
  assert(uv.fs_lstat(dir .. "/link").type == "link")
end)

test("permission failures leave the source and any destination unchanged", function(dir)
  write(dir .. "/source", "safe\n")
  vim.fn.mkdir(dir .. "/locked", "p")
  assert(uv.fs_chmod(dir .. "/locked", 320))
  local success, result = pcall(ops.move, dir .. "/source", dir .. "/locked/moved")
  assert(uv.fs_chmod(dir .. "/locked", 448))
  assert(success and not result and read(dir .. "/source") == "safe\n")
  assert(not uv.fs_lstat(dir .. "/locked/moved"))
end)

test("copy failure removes only its temporary copy and preserves the source", function(dir)
  write(dir .. "/source/a", "source\n"); write(dir .. "/source/b", "more\n")
  local original = uv.fs_copyfile
  uv.fs_copyfile = function(src, dst, ...)
    if src == dir .. "/source/b" then return nil, "injected copy failure" end
    return original(src, dst, ...)
  end
  local success, result = pcall(ops.copy, dir .. "/source", dir .. "/destination")
  uv.fs_copyfile = original
  assert(success and not result and not uv.fs_lstat(dir .. "/destination"))
  assert(read(dir .. "/source/a") == "source\n" and read(dir .. "/source/b") == "more\n")
  local handle = assert(uv.fs_scandir(dir))
  while true do local name = uv.fs_scandir_next(handle); if not name then break end
    assert(not name:find(".nvim-copy-", 1, true), "partial copy was left behind")
  end
end)

test("unsafe roots and invalid trash identifiers are rejected", function(dir)
  assert(not ops.move(dir, dir .. "/inside"))
  assert(not ops.trash("/"))
  assert(not ops.restore("../outside"))
  assert(not ops.create(dir .. "/missing/child", "file"))
end)

print(string.format("\n%d operations tests passed", passed))
vim.cmd(failed > 0 and "cquit 1" or "qa!")
