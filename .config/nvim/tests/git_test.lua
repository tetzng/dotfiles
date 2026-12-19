local passed, failures = 0, 0
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR))
local root = base .. "/git '$HOME 日本語"
local file = root .. "/odd % '$HOME :\tline\nname.txt"
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb")); f:write(text); f:close()
end
local function git(cwd, ...)
  local argv = { "git", "--literal-pathspecs", "-C", cwd }
  vim.list_extend(argv, { ... })
  local result = vim.system(argv, { text = true }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
vim.fn.mkdir(root, "p")
git(root, "init", "-b", "main")
git(root, "config", "user.name", "Reader Test")
git(root, "config", "user.email", "reader@example.invalid")
write(file, "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n")
git(root, "add", "--", file)
git(root, "commit", "-m", "fixture")
local ok, module = pcall(require, "config.git")
if ok then module.setup() end
local function test(name, fn)
  local success, err = pcall(fn)
  if success then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end
local function edit(path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf); vim.api.nvim_set_current_buf(buf)
  return buf
end
local function wait_for(fn, message)
  assert(vim.wait(6000, fn, 15), message or "Git state did not update")
end
local function state(buf) return vim.b[buf].reader_git end
local function counts(buf, add, change, remove)
  local updated = vim.wait(6000, function()
    local s = state(buf)
    return s and not s.reason and s.added == add and s.changed == change and s.removed == remove
  end, 15)
  assert(updated, ("expected +%d ~%d -%d; got %s"):format(add, change, remove, vim.inspect(state(buf))))
end
local function marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().reader_git, 0, -1, { details = true })
end
local function key(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end
local buf
test("Git setup provides read-only reader commands", function()
  assert(ok, "Git reader module is missing")
  assert(vim.fn.exists(":GitRefresh") == 2 and vim.fn.exists(":GitToggle") == 2)
  assert(vim.fn.exists(":GitPreview") == 2)
end)
if not ok then vim.cmd("cquit 1"); return end
test("literal tracked filenames show index versus unsaved changes", function()
  buf = edit(file); counts(buf, 0, 0, 0)
  assert(state(buf).branch == "main")
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "changed two", "new line" })
  counts(buf, 1, 1, 0)
  local signs = marks(buf)
  assert(#signs == 2 and signs[1][2] == 1 and vim.trim(signs[1][4].sign_text) == "~", vim.inspect(signs))
  assert(signs[2][2] == 2 and vim.trim(signs[2][4].sign_text) == "+")
  assert(vim.fn.readfile(file)[2] == "two" and vim.bo[buf].modified)
end)
test("hunk navigation and preview inspect changes without editing", function()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "TWO", "three", "four", "five", "six", "SEVEN", "eight" })
  counts(buf, 0, 2, 0)
  vim.api.nvim_win_set_cursor(0, { 1, 0 }); key("]c")
  assert(vim.api.nvim_win_get_cursor(0)[1] == 2)
  key("]c"); assert(vim.api.nvim_win_get_cursor(0)[1] == 7)
  key("[c"); assert(vim.api.nvim_win_get_cursor(0)[1] == 2)
  local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  key("<Space>gp")
  local preview
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then preview = win end
  end
  assert(preview, "diff preview did not open")
  local preview_buf = vim.api.nvim_win_get_buf(preview)
  local text = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
  assert(text:find("-two", 1, true) and text:find("+TWO", 1, true))
  assert(not vim.bo[preview_buf].modifiable)
  vim.api.nvim_win_close(preview, true)
  assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
end)
test("preview rejects hunks immediately after an edit", function()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four", "five", "six", "seven", "eight" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd.GitPreview()
  local stale = false
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then stale = true; vim.api.nvim_win_close(win, true) end
  end
  assert(not stale, "old hunk preview appeared before the async refresh")
  counts(buf, 0, 0, 0)
end)
test("deletion at top and bottom anchors visible signs and counts", function()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "two", "three", "four", "five", "six", "seven" })
  counts(buf, 0, 0, 2)
  local signs = marks(buf)
  assert(#signs == 2 and signs[1][2] == 0 and signs[2][2] == 5)
  assert(vim.trim(signs[1][4].sign_text) == "_" and vim.trim(signs[2][4].sign_text) == "_", vim.inspect(signs))
end)
test("external staging and branch changes refresh the visible buffer", function()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "TWO", "three", "four", "five", "six", "seven", "eight" })
  counts(buf, 0, 1, 0)
  write(file, "one\nTWO\nthree\nfour\nfive\nsix\nseven\neight\n")
  git(root, "add", "--", file)
  counts(buf, 0, 0, 0)
  git(root, "switch", "-c", "reader/other")
  wait_for(function() return state(buf).branch == "reader/other" end, "branch remained stale")
end)
test("toggle clears signs and cancellation cannot restore them", function()
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "changed" })
  vim.cmd.GitRefresh(); vim.cmd.GitToggle()
  wait_for(function() return state(buf).reason == "Disabled" end)
  vim.wait(400, function() return false end, 20)
  assert(#marks(buf) == 0 and state(buf).reason == "Disabled")
  vim.cmd.GitToggle(); counts(buf, 0, 1, 0)
end)
test("rapid edits and buffer renaming reject old async responses", function()
  for i = 1, 20 do
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "edit " .. i }); vim.cmd.GitRefresh()
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "TWO", "three", "four", "five", "six", "seven", "eight" })
  counts(buf, 0, 0, 0)
  local next_path = root .. "/new % path"
  vim.api.nvim_buf_set_name(buf, next_path)
  vim.cmd.GitRefresh()
  wait_for(function() return state(buf).reason == "Untracked file" end)
  vim.wait(200, function() return false end, 20)
  assert(state(buf).reason == "Untracked file" and #marks(buf) == 0)
  vim.api.nvim_buf_set_name(buf, file); vim.cmd.GitRefresh(); counts(buf, 0, 0, 0)
end)
test("untracked and non-repository buffers clear stale Git information", function()
  local untracked = root .. "/untracked.txt"; write(untracked, "new\n")
  local b = edit(untracked)
  wait_for(function() return state(b) and state(b).reason == "Untracked file" end)
  assert(state(b).branch == "reader/other" and #marks(b) == 0)
  local outside = base .. "/outside.txt"; write(outside, "outside\n")
  b = edit(outside)
  wait_for(function() return state(b) and state(b).reason == "Not a Git repository" end)
  assert(not state(b).branch and #marks(b) == 0)
end)
test("linked worktrees resolve their own index and branch", function()
  local tree = base .. "/linked worktree"
  git(root, "worktree", "add", "-b", "reader/worktree", tree, "HEAD")
  local b = edit(tree .. "/" .. vim.fs.basename(file))
  counts(b, 0, 0, 0); assert(state(b).branch == "reader/worktree")
  vim.api.nvim_buf_set_lines(b, 0, 1, false, { "worktree changed" })
  counts(b, 0, 1, 0)
end)
for _, fixture in ipairs({
  { name = "utf8-bom", encoding = "utf-8", bom = "\239\187\191", dos = false },
  { name = "euc-jp", encoding = "euc-jp", bom = "", dos = false },
  { name = "utf8-dos", encoding = "utf-8", bom = "", dos = true },
  { name = "euc-jp-dos", encoding = "euc-jp", bom = "", dos = true },
  { name = "utf16le-bom", encoding = "utf-16le", bom = "\255\254", dos = false },
  { name = "utf16be-bom-dos", encoding = "ucs-2", bom = "\254\255", dos = true },
  { name = "utf8-bom-literal", encoding = "utf-8", bom = "\239\187\191", literal_bom = true },
  { name = "utf16le-bom-literal", encoding = "utf-16le", bom = "\255\254", literal_bom = true },
  { name = "utf16be-bom-literal", encoding = "ucs-2", bom = "\254\255", literal_bom = true, unavailable = true },
}) do
  local label = fixture.unavailable and ("lossy " .. fixture.name .. " index remains unavailable after editing")
    or ("decoded " .. fixture.name .. " index is clean and reports a real unsaved edit")
  test(label, function()
    local path = root .. "/" .. fixture.name .. ".txt"
    local first = (fixture.literal_bom and "\239\187\191" or "") .. "日本語"
    local content = first .. "\nsecond\n"
    if fixture.dos then content = content:gsub("\n", "\r\n") end
    local bytes = fixture.bom .. (fixture.encoding == "utf-8" and content or assert(vim.iconv(content, "utf-8", fixture.encoding)))
    assert(#bytes > #fixture.bom, "encoding fixture could not be built")
    write(path, bytes); git(root, "add", "--", path)
    local b = edit(path)
    assert(vim.api.nvim_buf_get_lines(b, 0, 1, false)[1] == first, "fixture was not decoded by Neovim")
    if fixture.unavailable then
      wait_for(function() return state(b) and state(b).reason == "Index encoding unavailable" end)
      assert(#marks(b) == 0)
      vim.api.nvim_buf_set_lines(b, 0, 1, false, { "変更した日本語" }); vim.cmd.GitRefresh()
      vim.wait(250, function() return false end, 10)
      wait_for(function() return state(b).reason == "Index encoding unavailable" end)
      assert(#marks(b) == 0)
      return
    end
    counts(b, 0, 0, 0); assert(#marks(b) == 0)
    vim.api.nvim_buf_set_lines(b, 0, 1, false, { "変更した日本語" })
    counts(b, 0, 1, 0)
    assert(#marks(b) == 1 and marks(b)[1][2] == 0)
    local f = assert(io.open(path, "rb")); local disk = f:read("*a"); f:close()
    assert(disk == bytes and vim.bo[b].modified)
  end)
end
test("undecodable index text is unavailable instead of producing lossy signs", function()
  local path = root .. "/invalid-euc-jp.txt"
  write(path, assert(vim.iconv("日本語\n", "utf-8", "euc-jp")))
  git(root, "add", "--", path)
  local b = edit(path); counts(b, 0, 0, 0)
  write(path, "\255invalid\n"); git(root, "add", "--", path); vim.cmd.GitRefresh()
  wait_for(function() return state(b) and state(b).reason == "Index encoding unavailable" end)
  assert(#marks(b) == 0 and not vim.bo[b].modified)
end)
test("decoded index expansion is bounded before diffing", function()
  local path = root .. "/expanded-euc-jp.txt"
  write(path, assert(vim.iconv(string.rep("日", 360000) .. "\n", "utf-8", "euc-jp")))
  git(root, "add", "--", path)
  local b = edit(path)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "small current buffer" }); vim.cmd.GitRefresh()
  wait_for(function() return state(b) and state(b).reason == "Index file too large" end)
  assert(#marks(b) == 0)
end)
test("empty tracked files remain clean while a newline-only file is distinct", function()
  local empty = root .. "/empty.txt"; write(empty, "")
  local newline = root .. "/newline.txt"; write(newline, "\n")
  git(root, "add", "--", empty, newline)
  local b = edit(empty); counts(b, 0, 0, 0)
  b = edit(newline); counts(b, 0, 0, 0)
  vim.bo[b].endofline = false; vim.cmd.GitRefresh(); counts(b, 0, 0, 1)
end)
test("binary and oversized index blobs have explicit disabled reasons", function()
  local binary = root .. "/binary.bin"; write(binary, "hello\0world\n")
  local huge = root .. "/large-index.txt"; write(huge, string.rep("x", 1100000))
  git(root, "add", "--", binary, huge)
  local b = edit(binary)
  wait_for(function() return state(b) and state(b).reason == "Binary content" end)
  b = edit(huge)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "small buffer" }); vim.cmd.GitRefresh()
  wait_for(function() return state(b) and state(b).reason == "Index file too large" end)
  assert(#marks(b) == 0)
end)
test("unsaved NUL content disables the line diff instead of inventing extra lines", function()
  local b = edit(file)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "NUL\0inside a line" })
  vim.cmd.GitRefresh()
  wait_for(function() return state(b) and state(b).reason == "Binary content" end)
  assert(#marks(b) == 0)
end)
test("large buffers publish a reason instead of running an unbounded diff", function()
  local b = edit(file)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { string.rep("x", 1100000) })
  vim.cmd.GitRefresh()
  wait_for(function() return state(b).reason and state(b).reason:find("large") end)
  assert(#marks(b) == 0)
end)
test("buffer wipe cancels pending work without asynchronous errors", function()
  local errors = {}; local original = vim.notify
  vim.notify = function(message, level) if level == vim.log.levels.ERROR then errors[#errors + 1] = message end end
  local b = edit(root .. "/untracked.txt"); vim.cmd.GitRefresh()
  vim.api.nvim_buf_delete(b, { force = true })
  vim.wait(300, function() return false end, 15)
  vim.notify = original
  assert(#errors == 0, table.concat(errors, "\n"))
end)
test("project hunks include unsaved edits across loaded files and ignore stale positions", function()
  local folder = base .. "/hunk list"
  write(folder .. "/a", "old\nsecond\n")
  write(folder .. "/b", "first\nold\n")
  git(folder, "init", "-b", "main")
  git(folder, "add", "--", "a", "b")
  local a = edit(folder .. "/a")
  vim.bo[a].buflisted = true
  vim.api.nvim_buf_set_lines(a, 0, 1, false, { "edited first" })
  counts(a, 0, 1, 0)
  local b = edit(folder .. "/b")
  vim.bo[b].buflisted = true
  vim.api.nvim_buf_set_lines(b, 1, 2, false, { "edited second" })
  counts(b, 0, 1, 0)
  vim.cmd.GitHunks()
  local list = vim.fn.getqflist()
  assert(#list == 2 and list[1].bufnr == a and list[1].lnum == 1)
  assert(list[2].bufnr == b and list[2].lnum == 2)
  vim.cmd.cfirst()
  assert(vim.api.nvim_get_current_buf() == a)
  key("]q")
  assert(vim.api.nvim_get_current_buf() == b and vim.fn.line(".") == 2)
  counts(a, 0, 1, 0)
  counts(b, 0, 1, 0)
  vim.api.nvim_buf_set_lines(a, 0, 0, false, { "inserted" })
  vim.cmd.GitHunks()
  assert(#vim.fn.getqflist() == 1 and vim.fn.getqflist()[1].bufnr == b)
  assert(vim.bo[a].modified and vim.bo[b].modified)
end)

test("hunk lists follow an untracked file when its buffer moves to a second project", function()
  local first = base .. "/first hunk repo"
  local second = base .. "/second hunk repo"
  local function fixture(dir)
    write(dir .. "/tracked", "before\n")
    git(dir, "init", "-b", "main")
    git(dir, "add", "--", "tracked")
    local b = edit(dir .. "/tracked")
    vim.bo[b].buflisted = true
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "after" })
    counts(b, 0, 1, 0)
    return b
  end
  local a, b = fixture(first), fixture(second)
  write(first .. "/source", "before\n")
  git(first, "add", "--", "source")
  local source = edit(first .. "/source")
  counts(source, 0, 0, 0)
  vim.cmd.GitHunks()
  assert(vim.fn.getqflist()[1].bufnr == a)
  vim.api.nvim_buf_set_name(source, second .. "/new")
  vim.cmd.GitRefresh()
  wait_for(function() return state(source).reason == "Untracked file" end)
  vim.cmd.GitHunks()
  assert(#vim.fn.getqflist() == 1 and vim.fn.getqflist()[1].bufnr == b, "used previous repository")
end)

test("empty hunk refreshes clear only the active hunk list", function()
  local dir = base .. "/last hunk repo"
  write(dir .. "/tracked", "original\n")
  git(dir, "init", "-b", "main")
  git(dir, "add", "--", "tracked")
  local b = edit(dir .. "/tracked")
  vim.bo[b].buflisted = true
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "edited" })
  counts(b, 0, 1, 0)
  vim.cmd.GitHunks()
  assert(#vim.fn.getqflist() == 1)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "original" })
  counts(b, 0, 0, 0)
  vim.cmd.GitHunks()
  assert(#vim.fn.getqflist() == 0)
  vim.fn.setqflist({}, " ", { title = "Search", items = { { bufnr = b, lnum = 1, text = "keep" } } })
  vim.cmd.GitHunks()
  assert(vim.fn.getqflist()[1].text == "keep")
end)

test("conflict navigation highlights the current buffer without changing search or text", function()
  local path = base .. "/conflict.txt"
  write(path, "first\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\nlast\n")
  local b = edit(path)
  vim.fn.setreg("/", "keep me")
  key("]x")
  assert(vim.fn.line(".") == 2)
  key("]x")
  assert(vim.fn.line(".") == 4)
  key("[x")
  assert(vim.fn.line(".") == 2 and vim.fn.getreg("/") == "keep me" and not vim.bo[b].modified)
  assert(vim.iter(vim.fn.getmatches()):any(function(item) return item.group == "ReaderConflict" end))
  edit(file)
  assert(not vim.iter(vim.fn.getmatches()):any(function(item) return item.group == "ReaderConflict" end))
end)

test("Git polling skips inactive tabs and refreshes their splits on return", function()
  local dir = base .. "/background"
  write(dir .. "/one", "one\n")
  write(dir .. "/two", "two\n")
  write(dir .. "/three", "three\n")
  git(dir, "init", "-b", "first")
  git(dir, "add", "--", "one", "two", "three")
  local first = edit(dir .. "/one")
  vim.cmd.vsplit()
  local second = edit(dir .. "/two")
  counts(first, 0, 0, 0)
  counts(second, 0, 0, 0)
  vim.cmd.tabnew()
  local active = edit(dir .. "/three")
  counts(active, 0, 0, 0)
  git(dir, "symbolic-ref", "HEAD", "refs/heads/second")
  vim.api.nvim_exec_autocmds("FocusGained", {})
  wait_for(function() return state(active).branch == "second" end, "active tab not refreshed")
  vim.wait(250, function() return state(first).branch == "second" or state(second).branch == "second" end, 10)
  local unchanged = state(first).branch == "first" and state(second).branch == "first"
  vim.cmd.tabclose()
  wait_for(function() return state(first).branch == "second" and state(second).branch == "second" end, "returned tab did not refresh")
  vim.cmd.only()
  assert(unchanged, "inactive tab refreshed in the background")
end)

print(("Git tests: %d passed, %d failed"):format(passed, failures))
if failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
