local function fail(message)
  io.stderr:write(message .. "\n")
  vim.cmd("cquit 1")
end

if vim.fn.exists(":SearchFiles") ~= 2 or vim.fn.exists(":SearchGrep") ~= 2 then
  fail("FAIL: file search and live grep commands are not registered")
end

local search = require("config.search")
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR))
local project = base .. "/project (test) ' space"
local worker = vim.fn.stdpath("config") .. "/lua/config/search/worker.lua"
local failures, passed = 0, 0
local notifications = {}
vim.notify = function(message, level)
  notifications[#notifications + 1] = { message = message, level = level }
end

local function write(path, contents)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb"))
  file:write(contents)
  file:close()
end

write(project .. "/.git/HEAD", "ref: refs/heads/main\n")
write(project .. "/.git/config", "[core]\nrepositoryformatversion = 0\n")
write(project .. "/.gitignore", "ignored.txt\n")
write(project .. "/ignored.txt", "search_needle\n")
write(project .. "/.hidden.txt", "hidden_visible\n")
write(project .. "/.git/private", "search_needle\n")
write(project .. "/src/main.lua", "local value = 1\n-- search_needle 日本語\n")
write(project .. "/other.txt", "original\n")
local unusual = project .. "/odd ' $(touch file_injected):\tline\nname.lua"
write(unusual, "-- preview_marker\n-- oddneedle\n")
write(project .. "/shell.txt", "`touch query_injected`\n")
write(project .. "/$HOME.txt", "literal_filename_marker\n")
write(project .. "/binary.bin", "abc\0def")
write(project .. "/large.txt", string.rep("x", 2 * 1024 * 1024 + 1))
vim.cmd.cd(vim.fn.fnameescape(base))

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("ok - " .. name)
  else
    failures = failures + 1
    io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n")
    io.stderr:write("current file: " .. vim.inspect(vim.api.nvim_buf_get_name(0)) .. "\n")
    if #notifications > 0 then io.stderr:write(vim.inspect(notifications[#notifications]) .. "\n") end
    search.close()
  end
end

local function records(data)
  local result = {}
  for record in data:gmatch("([^%z]+)%z") do
    local path, line, col, label = record:match("^([^\t]+)\t(%d+)\t(%d+)\t([^\t]*)")
    assert(path, "malformed candidate")
    path = path:gsub("^[^:]+:", "")
    result[#result + 1] = path == "!" and { message = label }
      or { path = vim.base64.decode(path), lnum = tonumber(line), col = tonumber(col), label = label }
  end
  return result
end

local function source(mode, query, ignored, root)
  local result = vim.system({ vim.v.progpath, "-l", worker, mode, root or project, query or "", ignored and "1" or "0" },
    { timeout = 10000 }):wait()
  assert(result.code == 0, result.stderr)
  return records(result.stdout)
end

test("file candidates preserve unusual names, show hidden files and respect ignore rules", function()
  local found = {}
  for _, entry in ipairs(source("files")) do
    assert(not entry.message, entry.message)
    found[entry.path] = true
    assert(not entry.label:find("[\r\n\t\27]"), "control character in display label")
  end
  assert(found[unusual] and found[project .. "/.hidden.txt"])
  assert(not found[project .. "/ignored.txt"] and not found[project .. "/.git/private"])
  local included = {}
  for _, entry in ipairs(source("files", "", true)) do included[entry.path or ""] = true end
  assert(included[project .. "/ignored.txt"] and not included[project .. "/.git/private"])
end)

test("rg JSON keeps colon/newline filenames and exact match locations", function()
  local matches = source("grep", "oddneedle")
  assert(#matches == 1 and matches[1].path == unusual)
  assert(matches[1].lnum == 2 and matches[1].col == 4)
  matches = source("grep", "search_needle")
  assert(#matches == 1 and matches[1].path == project .. "/src/main.lua")
  assert(matches[1].lnum == 2 and matches[1].col == 4)
end)

test("environment-variable syntax in filenames stays literal", function()
  local result = source("grep", "literal_filename_marker")
  assert(#result == 1 and result[1].path == project .. "/$HOME.txt")
end)

test("invalid regex is visible and empty query does not search every line", function()
  assert(#source("grep", "") == 0)
  local result = source("grep", "[")
  assert(#result == 1 and result[1].message:find("regex", 1, true))
  assert(#source("grep", "not_present_anywhere") == 0)
end)

test("large result sets are bounded and show that results were truncated", function()
  local root = base .. "/many"
  write(root .. "/rows.txt", string.rep("needle\n", 10050))
  local result = source("grep", "needle", false, root)
  assert(#result == 10001 and result[#result].message)
end)

test("preview shows the matched line and handles binary/large files", function()
  local function preview(path, line)
    local result = vim.system({ vim.v.progpath, "-l", worker, "preview", vim.base64.encode(path), tostring(line) },
      { timeout = 5000, env = { FZF_PREVIEW_LINES = "20", FZF_PREVIEW_COLUMNS = "70" } }):wait()
    assert(result.code == 0, result.stderr)
    return result.stdout
  end
  assert(preview(unusual, 2):find("oddneedle", 1, true))
  assert(preview(project .. "/binary.bin", 1):find("binary file", 1, true))
  assert(preview(project .. "/large.txt", 1):find("exceeds 2 MiB", 1, true))
  assert(vim.fn.filereadable(project .. "/file_injected") == 0)
end)

test("preview works without bat", function()
  local result = vim.system({ vim.v.progpath, "-l", worker, "preview", vim.base64.encode(unusual), "2" },
    { timeout = 5000, env = { PATH = base .. "/no-commands", NVIM_SEARCH_BAT = "" } }):wait()
  assert(result.code == 0 and result.stdout:find("oddneedle", 1, true))
  assert(not result.stdout:find("\27", 1, true))
end)

local function current_picker()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].buftype == "terminal" then
      return { win = win, buf = buf, job = vim.b[buf].terminal_job_id }
    end
  end
end

local function wait_for(fn, message)
  if vim.wait(6000, fn, 20) then return end
  local picker = current_picker()
  if picker then
    io.stderr:write(table.concat(vim.api.nvim_buf_get_lines(picker.buf, 0, -1, false), "\n") .. "\n")
  end
  if #notifications > 0 then io.stderr:write(vim.inspect(notifications[#notifications]) .. "\n") end
  error(message)
end

local function shown(picker, text)
  if not vim.api.nvim_buf_is_valid(picker.buf) then return false end
  return table.concat(vim.api.nvim_buf_get_lines(picker.buf, 0, -1, false), "\n"):find(text, 1, true) ~= nil
end

local function open(mode, query)
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {})
  search[mode]()
  local picker = assert(current_picker(), "picker did not open")
  wait_for(function() return shown(picker, mode == "files" and "Files>" or "Search>") end, "initial UI did not render")
  if query then vim.api.nvim_chan_send(picker.job, query) end
  return picker
end

local function accept(picker, key)
  vim.api.nvim_chan_send(picker.job, key or "\r")
  wait_for(function() return not vim.api.nvim_win_is_valid(picker.win) end, "picker did not close")
end

local function keys(sequence)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(sequence, true, false, true), "xt", false)
end

test("literal and regex searches differ and both preserve match positions", function()
  write(project .. "/brackets.txt", "ABC_[word]\nABC_w\n")
  local matches = source("literal", "ABC_[word]")
  assert(#matches == 1 and matches[1].lnum == 1 and matches[1].col == 1)
  matches = source("grep", "ABC_[word]")
  assert(#matches == 1 and matches[1].lnum == 2 and matches[1].col == 1)
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {})
  keys(" fF")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Literal>") end, "literal picker missing")
  vim.api.nvim_chan_send(picker.job, "ABC_[word]")
  wait_for(function() return shown(picker, "brackets.txt:1:1") end, "literal reload failed")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/brackets.txt")
end)

test("word and visual searches seed literal text without changing registers or running shell text", function()
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {})
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  keys(" fw")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "main.lua:2:4") and shown(picker, "Literal> search_needle") end,
    "current word was not searched")
  accept(picker, "\27")
  local text = [[a[b] ' $(touch visual_injected)]]
  write(project .. "/visual.txt", text .. "\nnext line\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/visual.txt" } }, {})
  vim.fn.setreg("a", "keep this")
  keys("gg0v$h fw")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "visual.txt:1:1") end, "visual literal search failed")
  accept(picker, "\27")
  assert(vim.fn.getreg("a") == "keep this" and vim.fn.filereadable(project .. "/visual_injected") == 0)
  keys("ggVj fw")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "visual.txt:1:1") end, "multiline visual search failed")
  accept(picker)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 1, 0 }))
end)

test("resume keeps query, mode, explicit scope and ignored flag even after Esc", function()
  local root = base .. "/scope ' $USER"
  write(root .. "/.ignore", "skipped.txt\n")
  write(root .. "/skipped.txt", "special[\n")
  local original = vim.api.nvim_get_current_buf()
  vim.api.nvim_cmd({ cmd = "SearchLiteral", args = { root }, bang = true, magic = { file = false } }, {})
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Literal>") end, "literal command did not open")
  vim.api.nvim_chan_send(picker.job, "special[")
  wait_for(function() return shown(picker, "skipped.txt:1:1") end, "ignored result missing")
  accept(picker, "\27")
  assert(vim.api.nvim_get_current_buf() == original)
  keys(" fp")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "Literal> special[") and shown(picker, "skipped.txt:1:1") end,
    "resume lost query, scope or mode")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/skipped.txt")
end)

local function fixture_git(root, command, input)
  local args = { "git", "--literal-pathspecs", "-C", root, "-c", "user.name=Reader", "-c", "user.email=reader@example.invalid" }
  vim.list_extend(args, command)
  local result = vim.system(args, { stdin = input, env = { GIT_CONFIG_NOSYSTEM = "1", GIT_CONFIG_GLOBAL = "/dev/null" } }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end

test("changed files include worktree, index, untracked paths and only the rename destination", function()
  local root = base .. "/git ' $USER repo"
  local function git(...) fixture_git(root, { ... }) end
  for _, name in ipairs({ "unchanged", "work tree", "index", "removed", "old name" }) do
    write(root .. "/" .. name, name .. "\n")
  end
  git("init", "-b", "main")
  git("add", ".")
  git("commit", "-m", "fixture")
  local renamed = "renamed ' $(touch git_injected)\nfile"
  git("mv", "old name", renamed)
  write(root .. "/work tree", "unstaged\n")
  write(root .. "/index", "staged\n")
  git("add", "index")
  assert(vim.uv.fs_unlink(root .. "/removed"))
  write(root .. "/new/untracked", "untracked\n")
  local found = {}
  local result = source("changed", "", false, root)
  for _, entry in ipairs(result) do
    assert(not entry.message, entry.message)
    found[entry.path:sub(#root + 2)] = entry.label:sub(2, 3)
  end
  assert(#result == 4 and vim.deep_equal(found, {
    ["work tree"] = " M", index = "M ", ["new/untracked"] = "??", [renamed] = "R ",
  }), vim.inspect(found))
  vim.api.nvim_set_current_buf(vim.fn.bufadd(root .. "/new/untracked"))
  keys(" fc")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Changes>") end, "changed files picker missing")
  vim.api.nvim_chan_send(picker.job, "renamed")
  wait_for(function() return shown(picker, "old name") end, "rename preview missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/" .. renamed)
  assert(vim.fn.filereadable(root .. "/git_injected") == 0)
end)

test("changed files keep readable UD and DU conflicts and omit absent paths", function()
  local root = base .. "/git conflicts"
  write(root .. "/ours", "local edit\n")
  write(root .. "/theirs", "other edit\n")
  fixture_git(root, { "init", "-b", "main" })
  local oid = vim.trim(fixture_git(root, { "hash-object", "-w", "ours" }))
  local index = {}
  for _, name in ipairs({ "ours", "theirs", "gone" }) do
    for _, stage in ipairs({ 1, name == "ours" and 2 or 3 }) do
      index[#index + 1] = ("100644 %s %d\t%s\n"):format(oid, stage, name)
    end
  end
  fixture_git(root, { "update-index", "--index-info" }, table.concat(index))
  local found = {}
  for _, item in ipairs(source("changed", "", false, root)) do
    if item.path then found[vim.fs.basename(item.path)] = item.label:sub(2, 3) end
  end
  assert(vim.deep_equal(found, { ours = "UD", theirs = "DU" }), vim.inspect(found))
end)

test("a vanished file does not replace quickfix or open an empty buffer", function()
  local target = project .. "/vanishing"
  write(target, "stale_marker\n")
  local before = vim.fn.getqflist()
  local picker = open("files", "vanishing")
  wait_for(function() return shown(picker, "stale_marker") end, "preview missing")
  assert(vim.uv.fs_unlink(target))
  accept(picker, "\17")
  assert(vim.deep_equal(before, vim.fn.getqflist()) and vim.api.nvim_buf_get_name(0) == project .. "/src/main.lua")
  assert(notifications[#notifications].message:find("stale", 1, true))
end)

for _, action in ipairs({ "Enter", "Ctrl-Q" }) do
  test(action .. " rejects text results after an in-place edit without replacing quickfix", function()
    local target = project .. "/in-place.txt"
    write(target, "head\nold_target\n")
    vim.fn.setqflist({ { filename = project .. "/other.txt", lnum = 1, text = "keep this list" } }, "r")
    local before = vim.fn.getqflist({ id = 0, items = 0 })
    local picker = open("grep", "old_target")
    wait_for(function() return shown(picker, "in-place.txt:2:1") end, "text result missing")
    local notice_count = #notifications
    write(target, "head\nnew_target\n")
    accept(picker, action == "Ctrl-Q" and "\17" or "\r")
    local after = vim.fn.getqflist({ id = 0, items = 0 })
    local current = vim.api.nvim_buf_get_name(0)
    if vim.bo.buftype == "quickfix" then vim.cmd.cclose() end
    assert(vim.deep_equal(before, after), "quickfix was replaced")
    assert(current == project .. "/src/main.lua", "jumped to an unrelated line")
    assert(#notifications > notice_count and notifications[#notifications].message:find("stale", 1, true))
  end)
end

for _, action in ipairs({ "Enter", "Ctrl-Q" }) do
  test(action .. " rejects a text hit shifted by an unsaved insertion", function()
    local alias = action == "Ctrl-Q"
    local name, needle = alias and "alias.txt" or "current.txt", alias and "alias_needle" or "current_needle"
    local path = project .. "/" .. name
    write(path, "head\n" .. needle .. "\n")
    local opened = path
    if alias then
      opened = project .. "/symbolic link"
      assert(vim.uv.fs_symlink(path, opened))
    end
    vim.api.nvim_cmd({ cmd = "edit", args = { opened } }, {})
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "unsaved insertion" })
    if alias then vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {}) end
    local original = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.fn.setqflist({ { bufnr = original, lnum = 1, text = "keep this list" } }, "r")
    local before = vim.fn.getqflist({ id = 0, items = 0 })
    keys(alias and " fF" or " ff")
    local picker = assert(current_picker())
    wait_for(function() return shown(picker, alias and "Literal>" or "Search>") end, "text picker missing")
    vim.api.nvim_chan_send(picker.job, needle)
    wait_for(function() return shown(picker, name .. ":2:1") end, "saved text result missing")
    local marked = shown(picker, "● " .. name)
    local count = #notifications
    accept(picker, alias and "\17" or "\r")
    local unchanged = vim.deep_equal(before, vim.fn.getqflist({ id = 0, items = 0 }))
    local stayed = vim.api.nvim_get_current_buf() == original and vim.api.nvim_win_get_cursor(0)[1] == 1
    if vim.bo.buftype == "quickfix" then vim.cmd.cclose() end
    assert(vim.bo[buf].modified and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "unsaved insertion")
    assert(vim.fn.readfile(path)[1] == "head")
    vim.api.nvim_buf_delete(buf, { force = true })
    assert(unchanged, "quickfix was replaced")
    assert(stayed, "jumped to an unrelated line")
    assert(marked, "unsaved alias was not marked on its disk path")
    assert(#notifications > count and notifications[#notifications].message:find("stale", 1, true))
  end)
end

test("quickfix keeps unchanged hits in a modified buffer and skips edited lines", function()
  local path = project .. "/partly edited.txt"
  write(path, "keep mixed_hit\r\nlose mixed_hit\r\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { path } }, {})
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "unsaved replacement" })
  local picker = open("grep", "mixed_hit")
  wait_for(function() return shown(picker, "2/2") end, "both saved hits missing")
  wait_for(function() return shown(picker, "● partly edited.txt") end, "modified marker missing from disk results")
  vim.api.nvim_chan_send(picker.job, "\27a")
  wait_for(function() return shown(picker, "2/2 (2)") end, "selection missing")
  accept(picker, "\17")
  local list = vim.fn.getqflist()
  if vim.bo.buftype == "quickfix" then vim.cmd.cclose() end
  assert(vim.bo[buf].modified and vim.fn.readfile(path)[2] == "lose mixed_hit")
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(#list == 1 and list[1].bufnr == buf and list[1].lnum == 1 and list[1].col == 6, vim.inspect(list))
end)

test("text search respects forced Unix line endings on a CRLF file", function()
  local path = project .. "/forced.txt"
  write(path, "head\r\nforced_eol_hit\r\n")
  vim.cmd("edit ++ff=unix " .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  assert(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "forced_eol_hit\r")
  search.grep({ cwd = project, query = "forced_eol_hit" })
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "1/1") end, "CRLF match missing")
  accept(picker)
  assert(vim.api.nvim_get_current_buf() == buf and vim.api.nvim_win_get_cursor(0)[1] == 2)
  assert(not vim.bo[buf].modified)
end)

test("extension searches scope text hits, retain ignore rules and resume", function()
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {})
  write(project .. "/scope.lua", "local s = 'scoped_needle'\n")
  write(project .. "/scope.js", "var s = 'scoped_needle'\n")
  write(project .. "/.git/private.lua", "scoped_needle\n")
  vim.cmd("SearchExtension lua")
  local picker = assert(current_picker())
  vim.api.nvim_chan_send(picker.job, "scoped_needle")
  wait_for(function() return shown(picker, "1/1") and shown(picker, "scope.lua") end, "extension scope missing")
  accept(picker, "\27")
  search.resume()
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "1/1") and shown(picker, "scope.lua") end, "extension not retained")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/scope.lua")
end)

test("review notes are searchable without editing the query", function()
  write(project .. "/notes.lua", "-- FIXME: marker\n-- TODO: marker\n-- NOTE: marker\n")
  vim.cmd.SearchNotes()
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "3/3") and shown(picker, "notes.lua") end, "notes not listed")
  accept(picker, "\27")
end)

test("mode and ignored-file toggles retain the live query", function()
  local picker = open("grep", "search_needle")
  wait_for(function() return shown(picker, "1/1") end, "grep result missing")
  accept(picker, "\27i")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "2/2") and shown(picker, "ignored.txt") end, "ignored file missing")
  accept(picker, "\27r")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "Literal>") and shown(picker, "2/2") end, "literal mode missing")
  accept(picker, "\27")
end)

test("ignored-only results can be enabled from an empty picker", function()
  local root = base .. "/ignored only"
  write(root .. "/.ignore", "private.txt\n")
  write(root .. "/private.txt", "only_inside_ignored\n")
  search.grep({ cwd = root, query = "only_inside_ignored" })
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "0/0") end, "empty results missing")
  accept(picker, "\27i")
  picker = assert(current_picker(), "empty result toggle closed the picker")
  wait_for(function() return shown(picker, "private.txt") end, "ignored-only result missing")
  accept(picker, "\27")
end)

test("accepting a new query before live results refresh does not jump to the old match", function()
  local picker = open("grep", "oddneedle")
  wait_for(function() return shown(picker, ":2:4") end, "initial live result missing")
  accept(picker, "no_match\r")
  assert(vim.api.nvim_buf_get_name(0) == project .. "/src/main.lua")
end)

local function candidates(mode)
  local dir = vim.fn.tempname()
  assert(vim.uv.fs_mkdir(dir, tonumber("700", 8)))
  local message = require("config.search.sources").prepare({ mode = mode, temp = dir })
  assert(not message, message)
  local input = assert(io.open(dir .. "/input", "rb"))
  local data = input:read("*a")
  input:close()
  vim.fn.delete(dir, "rf")
  return records(data)
end

test("pins survive across sessions and stay in their own project", function()
  local saved = project .. "/pinned [one] $HOME.txt"
  write(saved, "pinned_file_preview\n")
  local child = vim.system({ vim.v.progpath, "--headless", "-n", "-i", "NONE", saved, "-c", "ReaderPin", "-c", "qa!" },
    { text = true, timeout = 5000 }):wait()
  assert(child.code == 0 and not child.stderr:find("Error", 1, true), child.stderr)
  local other = base .. "/another project"
  write(other .. "/.git/HEAD", "ref: refs/heads/main\n")
  write(other .. "/other.txt", "unrelated\n")
  vim.api.nvim_set_current_buf(vim.fn.bufadd(other .. "/other.txt"))
  keys(" fi")
  assert(not current_picker() and notifications[#notifications].message:find("pinned"))
  vim.cmd.lcd(vim.fn.fnameescape(project .. "/src"))
  vim.cmd.enew()
  keys(" fi")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "pinned_file_preview") end, "pinned preview missing")
  accept(picker)
  vim.cmd.lcd(vim.fn.fnameescape(base))
  assert(vim.api.nvim_buf_get_name(0) == saved)
  vim.cmd.ReaderPin()
  keys(" fi")
  assert(not current_picker() and notifications[#notifications].message:find("pinned"))
end)

test("pin and history searches recheck sensitive targets before preview and selection", function()
  local saved = project .. "/new alias.txt"
  write(saved, "safe_preview\n")
  write(project .. "/.env", "hidden_target\n")
  vim.api.nvim_set_current_buf(vim.fn.bufadd(saved))
  vim.cmd.ReaderPin()
  local original = vim.fn.bufadd(project .. "/other.txt")
  vim.api.nvim_set_current_buf(original)
  keys(" fi")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "safe_preview") end, "pin preview missing")
  assert(vim.uv.fs_unlink(saved))
  assert(vim.uv.fs_symlink(project .. "/.env", saved))
  accept(picker)
  assert(vim.api.nvim_get_current_buf() == original)
  for _, mode in ipairs({ "pins", "jumps", "recent" }) do
    local result = vim.system({ vim.v.progpath, "-l", worker, "preview", vim.base64.encode(saved), "1" },
      { env = { NVIM_SEARCH_MODE = mode, NVIM_SEARCH_ROOT = project } }):wait()
    assert(result.code == 0 and not result.stdout:find("hidden_target", 1, true), mode)
  end
end)

test("jump search restores a line and column without previewing sensitive files", function()
  local file = project .. "/jumps.txt"
  write(file, "one\nlocation_preview\nthree\n")
  write(project .. "/.env", "do_not_show\n")
  vim.cmd.clearjumps()
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/.env" } }, {})
  vim.api.nvim_cmd({ cmd = "edit", args = { file } }, {})
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  keys("G")
  keys(" fj")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "location_preview") end, "jump preview missing")
  assert(not shown(picker, ".env"))
  accept(picker)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 3 }))
end)

test("recent files keep closed visits with empty ShaDa while skipping missing and sensitive files", function()
  local dir = base .. "/session visits"
  local kept, missing, secret = dir .. "/closed notes", dir .. "/missing", dir .. "/.env.test"
  assert(#vim.v.oldfiles == 0)
  for _, name in ipairs({ missing, secret, kept }) do
    write(name, "session_notes\n")
    vim.api.nvim_cmd({ cmd = "edit", args = { name } }, {})
    keys(" bd")
  end
  assert(vim.uv.fs_unlink(missing))
  local visits = {}
  for _, item in ipairs(candidates("recent")) do
    if vim.startswith(item.path, dir) then visits[#visits + 1] = item.path end
  end
  assert(vim.deep_equal(visits, { kept }), vim.inspect(visits))
  keys(" fr")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Recent>") end, "recent picker missing")
  vim.api.nvim_chan_send(picker.job, "closed notes")
  wait_for(function() return shown(picker, "session_notes") end, "closed file missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == kept)
end)

test("recent files skip sensitive, aliased, missing and duplicate paths", function()
  local history = base .. "/history"
  local ordinary = history .. "/reading notes.txt"
  local denied = { ".env", ".env.local", ".ssh/config", "id_ed25519", "private.pem", "credentials.json", ".secrets.zsh" }
  write(ordinary, "recent_preview\n")
  local old = { ordinary, ordinary, history .. "/missing", history .. "/alias" }
  for _, name in ipairs(denied) do
    write(history .. "/" .. name, "private\n")
    old[#old + 1] = history .. "/" .. name
  end
  assert(vim.uv.fs_symlink(history .. "/.env", history .. "/alias"))
  vim.g.test_oldfiles = old
  vim.cmd("call extend(v:oldfiles, g:test_oldfiles)")
  local count = 0
  for _, item in ipairs(candidates("recent")) do
    if vim.startswith(item.path, history) then
      assert(item.path == ordinary, item.path)
      count = count + 1
    end
  end
  assert(count == 1, "duplicate or missing recent file")
  keys(" fr")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Recent>") end, "recent picker missing")
  vim.api.nvim_chan_send(picker.job, "reading notes")
  wait_for(function() return shown(picker, "recent_preview") end, "recent preview missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == ordinary)
end)

test("buffer picker follows most recent visits and reuses the modified buffer", function()
  local first, second = base .. "/first buffer", base .. "/second buffer"
  write(first, "one\n")
  write(second, "two\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { first } }, {})
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_cmd({ cmd = "edit", args = { second } }, {})
  local other = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_buf(buf)
  local list = candidates("buffers")
  assert(list[1].path == first and list[2].path == second, vim.inspect(list))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved one" })
  vim.api.nvim_set_current_buf(other)
  keys(" fb")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Buffers>") and shown(picker, "[+] first buffer")
    and shown(picker, "second buffer") end, "unfiltered buffer list missing")
  vim.api.nvim_chan_send(picker.job, "first buffer")
  wait_for(function() return shown(picker, "[+] first buffer") and not shown(picker, "second buffer") end,
    "buffer selection did not narrow to the modified file")
  accept(picker)
  assert(vim.api.nvim_get_current_buf() == buf and vim.bo.modified and vim.api.nvim_get_current_line() == "unsaved one")
  vim.api.nvim_set_current_buf(other)
  keys(" bm")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "Modified>") and shown(picker, "1/1") end, "modified filter failed")
  accept(picker, "\17")
  local qf = vim.fn.getqflist()
  assert(#qf == 1 and qf[1].bufnr == buf and vim.fn.readfile(first)[1] == "one")
  vim.cmd.cclose()
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("line search previews and jumps to unsaved lines in an unnamed buffer", function()
  vim.cmd.enew()
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved_context", "body", "needle unsaved", "after" })
  keys(" fl")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Lines>") end, "line picker missing")
  vim.api.nvim_chan_send(picker.job, "needle")
  wait_for(function() return shown(picker, "1/4") and shown(picker, "unsaved_context") end, "unsaved preview missing")
  accept(picker)
  assert(vim.api.nvim_get_current_buf() == buf and vim.bo.modified)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 3, 0 }))
  keys(" fp")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "Lines> needle") and shown(picker, "1/4") end, "line query resume failed")
  accept(picker, "\17")
  local qf = vim.fn.getqflist()
  assert(#qf == 1 and qf[1].bufnr == buf and qf[1].lnum == 3)
  vim.cmd.cclose()
  keys(" fl")
  picker = assert(current_picker())
  wait_for(function() return shown(picker, "needle unsaved") end, "line search result missing")
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "another change" })
  accept(picker)
  assert(vim.api.nvim_win_get_cursor(0)[1] == 3 and notifications[#notifications].message:find("stale", 1, true))
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("wiped picker targets are not recreated on selection", function()
  local path = base .. "/closing buffer"
  write(path, "wipe_me\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { path } }, {})
  local victim = vim.api.nvim_get_current_buf()
  vim.cmd.enew()
  local original = vim.api.nvim_get_current_buf()
  keys(" fb")
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "Buffers>") end, "buffer picker missing")
  vim.api.nvim_chan_send(picker.job, "closing buffer")
  wait_for(function() return shown(picker, "wipe_me") end, "target missing")
  vim.api.nvim_buf_delete(victim, {})
  accept(picker)
  assert(vim.api.nvim_get_current_buf() == original and vim.fn.bufnr(path) == -1)
end)

test("a file picker keeps the previous mark and text search overrides it", function()
  local path = project .. "/marked.txt"
  write(path, "first\nsecond marked_needle\nthird\nfourth\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { path } }, {})
  vim.api.nvim_win_set_cursor(0, { 4, 2 })
  keys(" bd")
  local picker = open("files", "marked.txt")
  wait_for(function() return shown(picker, "marked_needle") end, "marked file preview missing")
  accept(picker)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 4, 2 }), vim.inspect(vim.api.nvim_win_get_cursor(0)))
  vim.cmd.enew()
  keys(" bo")
  picker = open("grep", "marked_needle")
  wait_for(function() return shown(picker, "marked.txt:2:8") end, "marked result missing")
  accept(picker)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 7 }))
end)

test("real fzf preview and selection safely open an unusual filename", function()
  local picker = open("files", "odd")
  wait_for(function() return shown(picker, "preview_marker") end, "preview did not render")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == unusual)
  assert(vim.fn.filereadable(project .. "/file_injected") == 0)
end)

test("live grep escapes the query and jumps to the result location", function()
  local picker = open("grep", "`touch query_injected`")
  wait_for(function() return shown(picker, "shell.txt:1:1") end, "live grep result did not render")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/shell.txt")
  assert(vim.fn.filereadable(project .. "/query_injected") == 0)
  picker = open("grep", "oddneedle")
  wait_for(function() return shown(picker, ":2:4") end, "match coordinates did not render")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == unusual)
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 3 }))
end)

test("filenames containing environment variables can be previewed and opened", function()
  local picker = open("files", "$HOME.txt")
  wait_for(function() return shown(picker, "literal_filename_marker") end, "literal filename preview missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/$HOME.txt")
end)

test("Git roots containing environment-variable syntax stay literal", function()
  local root = base .. "/$USER repo"
  write(root .. "/.git", "gitdir: " .. project .. "/.git\n")
  write(root .. "/nested/current.txt", "root_marker\n")
  write(root .. "/root-only.txt", "root_only_marker\n")
  for _, entry in ipairs(source("files", "", true, root)) do
    assert(entry.path ~= root .. "/.git", "worktree .git file must be excluded")
  end
  vim.api.nvim_set_current_buf(vim.fn.bufadd(root .. "/nested/current.txt"))
  search.files()
  local picker = assert(current_picker(), "literal Git root did not open")
  wait_for(function() return shown(picker, "Files>") end, "literal root UI missing")
  vim.api.nvim_chan_send(picker.job, "root-only.txt")
  wait_for(function() return shown(picker, "root_only_marker") end, "literal Git root result missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/root-only.txt")
end)

test("cancel preserves a dirty buffer and removes terminal job/buffer", function()
  local picker = open("files", "main")
  local original = vim.fn.bufnr(project .. "/src/main.lua")
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "unsaved change" })
  accept(picker, "\27")
  assert(vim.bo[original].modified)
  assert(vim.fn.readfile(project .. "/src/main.lua")[1] == "local value = 1")
  assert(not vim.api.nvim_buf_is_valid(picker.buf))
  assert(vim.fn.jobwait({ picker.job }, 0)[1] ~= -1)
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "local value = 1" })
  vim.bo[original].modified = false
end)

test("vertical split keeps the original window", function()
  local before = #vim.api.nvim_list_wins()
  local picker = open("files", "other.txt")
  wait_for(function() return shown(picker, "original") end, "selection preview missing")
  accept(picker, "\22")
  assert(#vim.api.nvim_list_wins() == before + 1)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/other.txt")
  vim.cmd.close()
end)

test("selected results can be kept in quickfix", function()
  local picker = open("grep", "search_needle")
  wait_for(function() return shown(picker, "main.lua:2:4") end, "grep result missing")
  accept(picker, "\17")
  local list = vim.fn.getqflist()
  assert(#list == 1 and list[1].lnum == 2 and list[1].col == 4)
  assert(vim.api.nvim_buf_get_name(list[1].bufnr) == project .. "/src/main.lua")
  assert(vim.bo.buftype == "quickfix")
  vim.cmd.cclose()
end)

test("all matching entries can be selected into quickfix", function()
  local candidates, expected = source("files"), {}
  for _, entry in ipairs(candidates) do
    if entry.path and entry.path:sub(-4) == ".txt" then expected[#expected + 1] = entry.path end
  end
  local picker = open("files", ".txt")
  local counts = ("%d/%d"):format(#expected, #candidates)
  wait_for(function() return shown(picker, counts .. " (0)") end, "complete file matches missing")
  vim.api.nvim_chan_send(picker.job, "\27a")
  wait_for(function() return shown(picker, counts .. " (" .. #expected .. ")") end, "all matches were not selected")
  accept(picker, "\17")
  local list, names = vim.fn.getqflist(), {}
  for _, item in ipairs(list) do names[vim.api.nvim_buf_get_name(item.bufnr)] = true end
  assert(#list == #expected, "quickfix did not retain every selected entry")
  for _, path in ipairs(expected) do assert(names[path], "quickfix omitted " .. path) end
  assert(not names[project .. "/ignored.txt"])
  vim.cmd.cclose()
end)

test("opening another file preserves unsaved edits", function()
  local picker = open("files", "other.txt")
  local original = vim.fn.bufnr(project .. "/src/main.lua")
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "keep unsaved" })
  wait_for(function() return shown(picker, "original") end, "selection preview missing")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/other.txt")
  assert(vim.bo[original].modified and vim.api.nvim_buf_get_lines(original, 0, 1, false)[1] == "keep unsaved")
  assert(vim.fn.readfile(project .. "/src/main.lua")[1] == "local value = 1")
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "local value = 1" })
  vim.bo[original].modified = false
end)

test("explicit command directory with spaces and bang includes ignored files", function()
  vim.cmd.enew()
  vim.cmd("SearchFiles! " .. vim.fn.fnameescape(project))
  local picker = assert(current_picker(), "explicit directory did not open")
  wait_for(function() return shown(picker, "Files>") end, "explicit directory did not render")
  vim.api.nvim_chan_send(picker.job, "ignored.txt")
  wait_for(function() return shown(picker, "search_needle") end, "ignored file was excluded")
  accept(picker)
  assert(vim.api.nvim_buf_get_name(0) == project .. "/ignored.txt")
end)

test("files outside a repository fall back to the working directory", function()
  write(base .. "/outside.txt", "outside\n")
  vim.api.nvim_cmd({ cmd = "edit", args = { base .. "/outside.txt" } }, {})
  vim.cmd.cd(vim.fn.fnameescape(base .. "/many"))
  search.files()
  local picker = assert(current_picker())
  wait_for(function() return shown(picker, "rows.txt") end, "cwd fallback did not search the current directory")
  accept(picker, "\27")
  vim.cmd.cd(vim.fn.fnameescape(base))
end)

test("closing the float externally stops the job, and a new picker can open", function()
  local picker = open("files")
  vim.api.nvim_win_close(picker.win, true)
  wait_for(function() return vim.fn.jobwait({ picker.job }, 0)[1] ~= -1 end, "orphaned fzf job")
  assert(not vim.api.nvim_buf_is_valid(picker.buf))
  picker = open("files")
  accept(picker, "\27")
end)

test("invalid search directory reports a useful error without opening UI", function()
  local count = #notifications
  search.files({ cwd = base .. "/does-not-exist" })
  assert(not current_picker() and #notifications == count + 1)
end)

test("file search from the explorer opens the result in the editor and preserves the tree", function()
  vim.api.nvim_cmd({ cmd = "edit", args = { project .. "/src/main.lua" } }, {})
  local origin = vim.api.nvim_get_current_win()
  local explorer = require("config.explorer")
  local tree = explorer.open()
  local tree_win, tree_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  assert(vim.bo[tree_buf].filetype == "explorer")
  local function selected(path)
    local item = tree.rows[vim.api.nvim_win_get_cursor(tree_win)[1]]
    return item and item.path == project .. "/" .. path
  end
  wait_for(function() return selected("src/main.lua") end, "Explorer did not reveal the starting file")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-p>", true, false, true), "xt", false)
  local picker = assert(current_picker(), "search did not open from explorer")
  wait_for(function() return shown(picker, "Files>") end, "file search did not render")
  vim.api.nvim_chan_send(picker.job, "other.txt")
  wait_for(function() return shown(picker, "original") end, "explorer root was not searched")
  assert(selected("src/main.lua"), "the preview moved the selection")
  accept(picker)
  wait_for(function() return selected("other.txt") end, "Explorer did not follow the accepted file")
  assert(vim.api.nvim_get_current_win() == origin and vim.api.nvim_buf_get_name(0) == project .. "/other.txt")
  assert(vim.api.nvim_win_is_valid(tree_win) and vim.api.nvim_win_get_buf(tree_win) == tree_buf)
  assert(vim.bo[tree_buf].filetype == "explorer")
  picker = open("grep", "oddneedle")
  wait_for(function() return shown(picker, "oddneedle") and shown(picker, ":2:") end, "grep result did not render")
  accept(picker)
  wait_for(function() return selected(vim.fs.basename(unusual)) end, "Explorer did not follow the grep result")
  assert(vim.api.nvim_get_current_win() == origin and vim.api.nvim_buf_get_name(0) == unusual)
  explorer.close()
end)

test("search dependency health check is available", function()
  vim.cmd("checkhealth config")
  local buf = vim.api.nvim_get_current_buf()
  wait_for(function()
    local report = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    return report:find("Custom reader configuration", 1, true) and report:find("rg:", 1, true) and report:find("fzf:", 1, true)
  end, "checkhealth did not report the search dependencies")
end)

if failures > 0 then fail(tostring(failures) .. " search tests failed") end
print(tostring(passed) .. " search tests passed")
vim.cmd("qa!")
