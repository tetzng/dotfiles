local api = vim.api
local root = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/safety fixtures"
vim.fn.mkdir(root, "p")
local passed, failures = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end

local function edit(path)
  api.nvim_cmd({ cmd = "edit", args = { path }, bang = true, magic = { file = false, bar = false } }, {})
  return api.nvim_get_current_buf()
end

local function save()
  api.nvim_buf_set_lines(0, 0, 1, false, { "edited" })
  vim.cmd("silent write")
  assert(not vim.bo.modified)
end

test("sensitive files and symlink targets keep in-memory undo without creating undo files", function()
  local secret = root .. "/.env.alias-target"
  vim.fn.writefile({ "original" }, secret)
  assert(vim.uv.fs_symlink(secret, root .. "/alias.txt"))
  vim.fn.mkdir(root .. "/.ssh")
  assert(vim.uv.fs_symlink(root .. "/.ssh", root .. "/linked directory"))
  for _, name in ipairs({ ".env", ".env.local", "deployment.key", "id_ed25519", "private.pem",
    "credentials.json", "alias.txt", "linked directory/new" }) do
    local path = root .. "/" .. name
    edit(path)
    assert(not vim.bo.undofile, name)
    local original = vim.fn.getline(1)
    api.nvim_buf_set_lines(0, 0, -1, false, { "secret " .. name })
    vim.cmd("silent write")
    assert(not vim.uv.fs_stat(vim.fn.undofile(path)), name)
    vim.cmd("silent undo")
    assert(vim.fn.getline(1) == original, name .. " undo did not restore original text")
  end
end)

test("renaming a normal buffer protects existing sensitive undo data", function()
  local path = root .. "/regular.txt"
  vim.fn.writefile({ "ordinary" }, path)
  edit(path)
  assert(vim.bo.undofile)
  save()
  assert(vim.uv.fs_stat(vim.fn.undofile(path)), "ordinary file has no persistent undo")
  local destination = root .. "/.env.renamed"
  local existing = vim.fn.undofile(destination)
  local undo = vim.fn.readfile(vim.fn.undofile(path), "b")
  vim.fn.writefile(undo, existing, "b")
  api.nvim_buf_set_lines(0, 0, 1, false, { "private" })
  api.nvim_cmd({ cmd = "saveas", args = { destination }, mods = { silent = true } }, {})
  assert(not vim.bo.undofile)
  assert(vim.deep_equal(vim.fn.readfile(existing, "b"), undo))
  edit(path)
  assert(vim.bo.undofile, "protection leaked to another buffer")
end)

test("oversized files skip Git, syntax and Tree-sitter but remain editable", function()
  local starts, runs = 0, 0
  local start, system = vim.treesitter.start, vim.system
  vim.treesitter.start = function(...) starts = starts + 1; return start(...) end
  vim.system = function(argv, ...)
    if argv[1] == "git" then runs = runs + 1 end
    return system(argv, ...)
  end
  local ok, err = pcall(function()
    for _, fixture in ipairs({
      { "document.md", vim.fn["repeat"]({ "# Heading" }, 5001) },
      { "large.json", { '{"data":"' .. string.rep("x", 1024 * 1024) .. '"}' } },
      { "large.log", vim.fn["repeat"]({ "line" }, 20001) },
      { "large.lua", { "-- " .. string.rep("a", 1024 * 1024) } },
    }) do
      local path = root .. "/" .. fixture[1]
      vim.fn.writefile(fixture[2], path)
      edit(path)
      vim.cmd.GitRefresh()
      assert(vim.b.reader_git.reason == "Buffer too large", fixture[1])
      local blame = require("config.blame").status()
      assert(blame.reason == "Buffer too large" and not blame.pending, fixture[1])
      assert(vim.bo.syntax == "" and not vim.b.ts_highlight, fixture[1])
      assert(starts == 0 and runs == 0 and not package.loaded["config.markdown"], fixture[1])
      api.nvim_buf_set_lines(0, -1, -1, false, { "last line" })
      vim.cmd("silent write")
      assert(vim.fn.readfile(path, "", -1)[1] == "last line")
    end
  end)
  vim.treesitter.start, vim.system = start, system
  assert(ok, err)
  local path = root .. "/small.md"
  vim.fn.writefile({ "# Small file" }, path)
  edit(path)
  assert(vim.bo.filetype == "markdown" and vim.b.ts_highlight and package.loaded["config.markdown"])
end)

test("idle checks reload unmodified files and leave local edits intact", function()
  local path = root .. "/reloaded.txt"
  vim.fn.writefile({ "before" }, path)
  edit(path)
  vim.fn.writefile({ "updated on disk" }, path)
  api.nvim_exec_autocmds("CursorHold", {})
  assert(vim.wait(500, function() return vim.fn.getline(1) == "updated on disk" end, 10))
  api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
  vim.fn.writefile({ "changed again on disk" }, path)
  api.nvim_exec_autocmds("CursorHold", {})
  vim.wait(50)
  assert(vim.bo.modified and vim.fn.getline(1) == "unsaved")
  assert(vim.fn.readfile(path)[1] == "changed again on disk")
end)

test("disk comparison reads literal paths and preserves unsaved text and CRLF files", function()
  local path = root .. "/100% $HOME | #.txt"
  vim.fn.writefile({ "unchanged\r", "saved\r" }, path)
  local buf = edit(path)
  api.nvim_buf_set_lines(buf, 1, 2, false, { "unsaved" })
  vim.fn.writefile({ "unchanged\r", "new disk text\r" }, path)
  vim.cmd.DiffDisk()
  local preview = api.nvim_get_current_buf()
  assert(vim.bo.buftype == "nofile" and vim.bo.filetype == "diff" and not vim.bo.modifiable)
  local diff = table.concat(api.nvim_buf_get_lines(preview, 0, -1, false), "\n")
  assert(diff:find("-new disk text\n+unsaved", 1, true) and not diff:find("-unchanged", 1, true), diff)
  api.nvim_feedkeys("q", "xt", false)
  assert(not api.nvim_buf_is_valid(preview) and api.nvim_get_current_buf() == buf)
  assert(vim.bo.modified and vim.fn.getline(2) == "unsaved" and not vim.wo.diff)
  assert(vim.fn.readfile(path, "b")[2] == "new disk text\r")
end)

test("disk comparison preserves explicit source encoding and file format", function()
  local path = root .. "/latin1 % $HOME | #.txt"
  vim.fn.writefile({ "\195\169" }, path)
  api.nvim_cmd({ cmd = "edit", args = { "++enc=latin1 " .. path }, magic = { file = false, bar = false } }, {})
  local buf, original = api.nvim_get_current_buf(), vim.fn.getline(1)
  assert(vim.bo.fileencoding == "latin1" and original ~= "é")
  api.nvim_buf_set_lines(buf, 0, 1, false, { "é" })
  vim.cmd.DiffDisk()
  assert(vim.bo.filetype == "diff", "the UTF-8 edit matched the Latin-1 disk text")
  local diff = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(diff:find("-" .. original .. "\n+é", 1, true), diff)
  vim.cmd.close()
  assert(api.nvim_get_current_buf() == buf and vim.bo.modified and vim.bo.fileencoding == "latin1")
  assert(vim.fn.readfile(path, "b")[1] == "\195\169")

  local dos = root .. "/literal CR.txt"
  vim.fn.writefile({ "unchanged\r", "old\r" }, dos)
  api.nvim_cmd({ cmd = "edit", args = { "++ff=unix " .. dos }, magic = { file = false, bar = false } }, {})
  assert(vim.bo.fileformat == "unix" and vim.fn.getline(1) == "unchanged\r")
  api.nvim_buf_set_lines(0, 1, 2, false, { "new\r" })
  vim.cmd.DiffDisk()
  local unix = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(unix:find("-old\r\n+new\r", 1, true) and not unix:find("-unchanged", 1, true), unix)
  vim.cmd.close()
end)

test("JSON preview formats unsaved text in a disposable split and rejects invalid input", function()
  local path = root .. "/preview.json"
  vim.fn.writefile({ "{}" }, path)
  local buf = edit(path)
  local text = '{"edited":[1,true,null]}'
  api.nvim_buf_set_lines(buf, 0, -1, false, { text })
  local original = vim.fn.exepath("jq")
  vim.cmd.JsonPreview()
  if original ~= "" then
    assert(vim.wait(2000, function() return api.nvim_get_current_buf() ~= buf end))
    assert(vim.bo.filetype == "json" and vim.bo.buftype == "nofile" and not vim.bo.modifiable)
    assert(vim.fn.line("$") > 1 and vim.fn.getline(2):find('"edited"', 1, true))
    api.nvim_feedkeys("q", "xt", false)
  end
  assert(vim.bo.modified and vim.fn.getline(1) == text and vim.fn.readfile(path)[1] == "{}")
  api.nvim_buf_set_lines(buf, 0, -1, false, { "invalid" })
  local notify, warning = vim.notify
  vim.notify = function(message) warning = message end
  vim.cmd.JsonPreview()
  vim.wait(1000, function() return warning ~= nil end)
  vim.notify = notify
  assert(warning and api.nvim_get_current_buf() == buf and vim.fn.getline(1) == "invalid")
end)

if failures > 0 then vim.cmd("cquit 1") end
print(passed .. " safety tests passed")
vim.cmd("qa!")
