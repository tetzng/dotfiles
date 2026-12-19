local api = vim.api
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/reader"
local root, name = base .. "/repo '$HOME 日本語", "sub/-odd # %:$HOME?[]\t\n日本.txt"
local path = root .. "/" .. name
local passed, failures, notice = 0, 0, nil
local function test(title, fn)
  notice = nil
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. title)
  else failures = failures + 1; io.stderr:write("FAIL - " .. title .. ": " .. tostring(err) .. "\n") end
end
local function write(file, text)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local f = assert(io.open(file, "wb")); f:write(text); f:close()
end
local function read(file)
  local f = assert(io.open(file, "rb")); local text = f:read("*a"); f:close(); return text
end
local function git(...)
  local argv = { "git", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", root }
  vim.list_extend(argv, { ... })
  local result = vim.system(argv):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
local function edit(file, row)
  local buf = vim.fn.bufadd(file)
  vim.fn.bufload(buf)
  api.nvim_set_current_buf(buf)
  api.nvim_win_set_cursor(0, { row or 1, 0 })
  return buf
end
local function key(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end
local function expect_notice(pattern)
  assert(vim.wait(4000, function() return notice ~= nil end, 10), "missing notice: " .. pattern)
  assert(notice:find(pattern, 1, true), notice)
end
local function select_item(choose)
  vim.ui.select = function(items, opts, respond)
    local item = choose(items, opts.format_item)
    respond(item)
  end
end
local function preview(trigger)
  local source = api.nvim_get_current_buf()
  trigger()
  assert(vim.wait(5000, function() return vim.bo.buftype == "nofile" or notice ~= nil end, 10), "no preview")
  assert(vim.bo.buftype == "nofile", notice)
  assert(not vim.bo.modifiable and vim.bo.readonly and not vim.bo.buflisted)
  local result = table.concat(api.nvim_buf_get_lines(0, 0, -1, true), "\n")
  key("q")
  assert(api.nvim_get_current_buf() == source)
  return result
end
vim.notify = function(message) notice = message end
vim.o.clipboard = ""
local original = "first\nsecond\n" .. string.rep("middle\n", 10) .. "last\n"
local committed = original:gsub("second", "committed")
local staged = committed:gsub("first", "staged")
local saved = staged:gsub("staged", "saved"):gsub("last", "saved end")
local old = "original %\nname.txt"
write(root .. "/" .. old, original)
git("init", "-b", "main")
git("config", "user.name", "Reader Test")
git("config", "user.email", "reader@example.invalid")
git("config", "commit.gpgsign", "false")
write(root .. "/deleted", "remove this line\n")
git("add", "--", old, "deleted")
git("commit", "-m", "Before rename")
vim.fn.mkdir(vim.fs.dirname(path), "p")
git("mv", "--", old, name)
git("commit", "-m", "Rename")
git("switch", "-c", "next")
write(path, committed)
git("add", "--", name)
git("commit", "-m", "Change second", "-m", "Details on two lines.\nNo modelines: vim: set number!")
write(path, staged)
write(root .. "/added", "new staged file\n")
git("add", "--", name, "added")
git("rm", "--", "deleted")
write(path, saved)
local marker = root .. "/external-ran"
write(root .. "/.gitattributes", "*.txt diff=reader\n")
for _, config in ipairs({ "diff.external", "diff.reader.command", "diff.reader.textconv", "core.fsmonitor" }) do
  git("config", config, "touch external-ran")
end
local index = read(root .. "/.git/index")
local buf = edit(path, 2)

test("reader commands load Git views on demand", function()
  assert(vim.uv.fs_realpath(vim.env.MYVIMRC) == vim.uv.fs_realpath(vim.fn.stdpath("config") .. "/init.lua"))
  assert(not package.loaded["config.git.views"])
  for _, name in ipairs({ "GitPreview", "GitDiff", "GitStaged", "GitHistory", "GitBlame" }) do
    assert(vim.fn.exists(":" .. name) == 2, name)
  end
end)
if vim.fn.exists(":GitDiff") ~= 2 then vim.cmd("cquit 1"); return end

test("unstaged diff covers all saved hunks and preserves unsaved changes", function()
  api.nvim_buf_set_lines(buf, 2, 3, true, { "only in buffer" })
  local diff = preview(function() key("<Space>gd") end)
  assert(diff:find("-staged", 1, true) and diff:find("+saved end", 1, true), diff)
  assert(not diff:find("only in buffer", 1, true))
  assert(vim.bo.modified and api.nvim_buf_get_lines(buf, 2, 3, true)[1] == "only in buffer")
  vim.cmd.edit({ bang = true })
end)

test("staged diff compares HEAD and the index", function()
  local diff = preview(function() key("<Space>gs") end)
  assert(diff:find("-first", 1, true) and diff:find("+staged", 1, true) and not diff:find("+saved", 1, true), diff)
end)

test("an explicit ref compares main with the saved file", function()
  local diff = preview(function() vim.cmd.GitDiff("main") end)
  assert(diff:find("-second", 1, true) and diff:find("+committed", 1, true) and diff:find("+saved end", 1, true), diff)
end)

test("option-shaped revisions and Ex metacharacters are literal", function()
  vim.g.reader_injected = 0
  vim.cmd("GitDiff --output=unexpected|let g:reader_injected=1")
  expect_notice("revision")
  assert(not vim.uv.fs_stat(root .. "/unexpected") and vim.g.reader_injected == 0)
end)

test("history follows a rename to the exact original blob", function()
  local labels = {}
  select_item(function(items, format)
    for i, item in ipairs(items) do labels[i] = format(item) end
    return items[3]
  end)
  local text = preview(function() key("<Space>gh") end)
  assert(#labels == 3 and labels[3]:find("Before rename", 1, true), vim.inspect(labels))
  assert(text .. "\n" == original, text)
end)

test("blame resolves the current committed line and full body immediately", function()
  api.nvim_win_set_cursor(0, { 2, 0 })
  local text = preview(function() key("<Space>gb") end)
  assert(text:find("Reader Test", 1, true) and text:find("Details on two lines.\nNo modelines", 1, true), text)
end)

test("blame refuses a changed line", function()
  api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd.GitBlame()
  expect_notice("Uncommitted line")
end)

test("inspecting Git never invokes external drivers or modifies files", function()
  assert(not vim.uv.fs_stat(marker), "a Git helper ran")
  assert(read(path) == saved and read(root .. "/.git/index") == index)
  assert(not vim.uv.fs_stat(root .. "/.git/index.lock"))
end)

test("untracked files and files outside a repository report a reason", function()
  write(root .. "/new", "new\n")
  edit(root .. "/new")
  vim.cmd.GitDiff()
  expect_notice("Untracked")
  notice = nil
  write(base .. "/outside", "outside\n")
  edit(base .. "/outside")
  vim.cmd.GitHistory()
  expect_notice("repository")
end)

test("Git is optional and late responses leave a different buffer alone", function()
  edit(path)
  local saved_path = vim.env.PATH
  vim.env.PATH = ""
  vim.cmd.GitHistory()
  vim.env.PATH = saved_path
  expect_notice("Git unavailable")
  notice = nil
  vim.cmd.GitStaged()
  local other = edit(base .. "/outside")
  vim.wait(300, function() return false end)
  assert(api.nvim_get_current_buf() == other and not notice)
end)

test("new and deleted files have staged previews", function()
  edit(root .. "/added")
  local added = preview(function() key("<Space>gs") end)
  assert(added:find("+new staged file", 1, true), added)
  vim.cmd.GitDiff()
  expect_notice("No changes")
  notice = nil
  edit(root .. "/deleted")
  local deleted = preview(function() key("<Space>gs") end)
  assert(deleted:find("-remove this line", 1, true), deleted)
end)

test("saved diffs decline configured clean filters", function()
  git("config", "filter.reader.clean", "touch external-ran")
  write(root .. "/.gitattributes", "*.txt filter=reader\n")
  edit(path)
  vim.cmd.GitDiff()
  expect_notice("filter")
  write(root .. "/.gitattributes", "*.txt diff=reader\n")
  assert(not vim.uv.fs_stat(marker))
end)

test("oversized patches are rejected without opening a partial view", function()
  edit(path)
  write(path, string.rep("oversized", 150000))
  vim.cmd.GitDiff()
  expect_notice("too large")
  write(path, saved)
  assert(api.nvim_get_current_buf() == buf)
end)

if failures > 0 then vim.cmd("cquit 1") end
print(tostring(passed) .. " reader tests passed")
vim.cmd("qa!")
