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
local exposed = false
vim.notify = function(message)
  notice = message
  if message:find("fake-password", 1, true) then exposed = true end
end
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
local max_lines = string.rep("x\n", 20000)
write(root .. "/at-limit", max_lines)
write(root .. "/past-limit", max_lines .. "x")
git("add", "--", old, "deleted", "at-limit", "past-limit")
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

for _, driver in ipairs({ "unset", "unspecified" }) do
  for _, kind in ipairs({ "clean", "process" }) do
    local config = "filter." .. driver .. "." .. kind
    test("saved diffs never run " .. config, function()
      local marker = config .. "-ran"
      git("config", config, "touch " .. marker)
      write(root .. "/.gitattributes", "*.txt filter=" .. driver .. "\n")
      edit(path)
      local ok, patch = pcall(preview, function() key("<Space>gd") end)
      write(root .. "/.gitattributes", "*.txt diff=reader\n")
      git("config", "--unset", config)
      assert(not vim.uv.fs_stat(root .. "/" .. marker), "Git ran " .. config)
      assert(ok, patch)
      assert(patch:find("-staged", 1, true) and patch:find("+saved end", 1, true), patch)
    end)
  end
end

test("oversized patches are rejected without opening a partial view", function()
  edit(path)
  write(path, string.rep("oversized", 150000))
  vim.cmd.GitDiff()
  expect_notice("too large")
  write(path, saved)
  assert(api.nvim_get_current_buf() == buf)
end)

test("history counts a final unterminated line against the 20000-line limit", function()
  select_item(function(items) return items[1] end)
  edit(root .. "/at-limit")
  local content = preview(function() key("<Space>gh") end)
  assert(content .. "\n" == max_lines)
  local original = edit(root .. "/past-limit")
  key("<Space>gh")
  assert(vim.wait(5000, function() return vim.bo.buftype == "nofile" or notice ~= nil end, 10))
  if vim.bo.buftype == "nofile" then
    key("q")
    error("history displayed 20001 lines")
  end
  assert(api.nvim_get_current_buf() == original and notice == "Git output too large", notice)
end)

test("permalink commands cover normal and visual selection", function()
  assert(vim.fn.exists(":GitPermalink") == 2)
  for _, mode in ipairs({ "n", "x" }) do assert(vim.fn.maparg(" gy", mode) ~= "") end
end)
if vim.fn.exists(":GitPermalink") ~= 2 then vim.cmd("cquit 1"); return end

local head = vim.trim(git("rev-parse", "HEAD"))
local url = "https://github.com/read-it/Code_v.2/blob/" .. head
  .. "/sub/-odd%20%23%20%25%3A%24HOME%3F%5B%5D%09%0A%E6%97%A5%E6%9C%AC.txt"
local function link(keys, suffix)
  vim.fn.setreg('"', "before", "v")
  key(keys)
  expect_notice(suffix and "Copied" or "")
  assert(not exposed, "remote credentials appeared in a notification")
  assert(vim.fn.getreg('"') == (suffix and (url .. suffix) or "before"), "unexpected register content")
end
test("missing origin reports an error without changing the register", function()
  edit(path, 2)
  link("<Space>gy")
  assert(notice:find("origin", 1, true), notice)
end)

test("SSH links pin HEAD and encode the exact path bytes", function()
  git("config", "remote.origin.url", "git@github.com:read-it/Code_v.2.git")
  edit(path, 2)
  link("<Space>gy", "#L2")
end)

test("permalinks compare against the original commit even with a local replacement", function()
  git("config", "remote.origin.url", "git@github.com:read-it/Code_v.2.git")
  git("replace", head, "HEAD^")
  edit(path, 2)
  local ok, err = pcall(link, "<Space>gy", "#L2")
  git("replace", "-d", head)
  assert(ok, err)
end)

test("a reverse visual selection copies a contiguous committed range", function()
  git("config", "remote.origin.url", "ssh://git@github.com:22/read-it/Code_v.2.git")
  edit(path, 4)
  link("V2k<Space>gy", "#L2-L4")
end)

test("HTTPS credentials never appear in the copied URL or notifications", function()
  git("config", "remote.origin.url", "https://user:fake-password@github.com/read-it/Code_v.2.git/")
  edit(path, 2)
  link("vj<Space>gy", "#L2-L3")
end)

test("foreign hosts and malformed GitHub remotes never produce links", function()
  for _, bad in ipairs({ "https://github.com.evil.invalid/read-it/Code", "git@example.invalid:read-it/Code",
    "https://fake-password@github.com/read-it/Code?token=fake-password", "https://github.com/read-it/.." }) do
    notice = nil
    git("config", "remote.origin.url", bad)
    link("<Space>gy")
    assert(notice:find("GitHub", 1, true))
  end
end)

test("unsaved changes, uncommitted lines, and staged additions refuse links", function()
  git("config", "remote.origin.url", "https://github.com/read-it/Code_v.2")
  edit(path)
  link("<Space>gy")
  assert(notice:find("Uncommitted", 1, true))
  notice = nil
  api.nvim_buf_set_lines(buf, 0, 1, true, { "unsaved" })
  link("<Space>gy")
  assert(vim.bo.modified and notice:find("Unsaved", 1, true))
  vim.cmd.edit({ bang = true })
  notice = nil
  edit(root .. "/added")
  link("<Space>gy")
  assert(notice:find("HEAD", 1, true))
end)

test("ambiguous selections in a changed file do not guess at line numbers", function()
  edit(path, 3)
  link("<Space>gy")
  assert(notice:find("Ambiguous", 1, true))
end)

test("shifted lines map to HEAD and selections crossing changes are refused", function()
  edit(path)
  local function change(text, row)
    notice = nil
    write(path, text)
    vim.cmd.edit({ bang = true })
    api.nvim_win_set_cursor(0, { row, 0 })
  end
  change("inserted\n" .. committed, 3)
  link("<Space>gy", "#L2")
  change(committed:gsub("committed", "new"), 1)
  link("V2j<Space>gy")
  assert(notice:find("Uncommitted", 1, true))
  change(committed:gsub("committed\n", ""), 1)
  link("Vj<Space>gy")
  assert(notice:find("Uncommitted", 1, true))
  change(saved, 1)
end)

test("Markdown decoration tolerates a missing document parser", function()
  local temp = api.nvim_create_buf(true, false)
  api.nvim_set_current_buf(temp)
  assert(vim.treesitter.language.add("markdown_inline"))
  local rtp = vim.o.runtimepath
  vim.o.runtimepath = vim.fn.stdpath("config")
  vim.bo.filetype = "markdown"
  local suppressed = vim.wait(1000, function()
    return vim.b.reader_markdown and vim.b.reader_markdown.reason == "Bundled Markdown parsers are unavailable"
  end, 10)
  vim.o.runtimepath = rtp
  api.nvim_buf_delete(temp, { force = true })
  assert(suppressed, "Markdown did not report the missing parser")
end)

local doc, target = root .. "/docs/index.md", root .. "/file $USER # %.md"
local document = {
  "# First ##", "", "~~~markdown", "# Inside fence", "[fake](inside.md)", "~~~",
  "", "Setext title", "---", "", "## Last", "", "[one](inside.md) [two](../file%20$USER%20%23%20%25.md#next-step)",
  "[angle](<../file $USER %23 %25.md> \"Title\")", "`[not a link](inside.md)`", "[anchor](#last)",
  "[escape](../../outside)", "[link](escape)", "[remote](https://example.invalid)", "[file](file://" .. base .. "/outside)",
  "[missing](missing.md)", "[encoded](%2e%2e/%2E%2E/outside)", "[absolute](" .. base .. "/outside)", "[alias](alias/return.md)",
}
write(doc, table.concat(document, "\n") .. "\n")
write(root .. "/docs/inside.md", "inside\n")
write(target, "# Start\n\n## Next step\n")
assert(vim.uv.fs_symlink(base .. "/outside", root .. "/docs/escape"))
assert(vim.uv.fs_symlink(base, root .. "/docs/alias"))
assert(vim.uv.fs_symlink(target, base .. "/return.md"))
local source = edit(doc)

test("document commands load only on use", function()
  assert(not package.loaded["config.document"])
  for _, cmd in ipairs({ "MarkdownHeadings", "MarkdownOpen", "ReaderSymbols" }) do
    assert(vim.fn.exists(":" .. cmd) == 2, cmd)
  end
end)
if vim.fn.exists(":MarkdownHeadings") ~= 2 then vim.cmd("cquit 1"); return end

local function pick(keys, index)
  local labels = {}
  select_item(function(items, format)
    for i, item in ipairs(items) do labels[i] = format(item) end
    return items[index]
  end)
  key(keys)
  assert(#labels > 0, notice or "empty picker")
  return labels
end

test("Markdown headings include Setext titles and exclude fenced Markdown", function()
  local labels = pick("<Space>mt", 2)
  assert(#labels == 3 and labels[1]:find("First", 1, true) and labels[2]:find("Setext title", 1, true), vim.inspect(labels))
  assert(api.nvim_win_get_cursor(0)[1] == 8)
  assert(vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, true), document))
end)

test("a stale picker cannot move a different buffer", function()
  local callback
  vim.ui.select = function(items, _, respond) callback = function() respond(items[2]) end end
  vim.cmd.MarkdownHeadings()
  local other = edit(path, 3)
  callback()
  assert(api.nvim_get_current_buf() == other and api.nvim_win_get_cursor(0)[1] == 3)
end)

test("only the link under the cursor opens, with encoded paths and a fragment", function()
  edit(doc, 13)
  api.nvim_win_set_cursor(0, { 13, 20 })
  key("<Space>mo")
  assert(api.nvim_buf_get_name(0) == target, notice)
  assert(api.nvim_win_get_cursor(0)[1] == 3)
  edit(doc, 14)
  vim.cmd.MarkdownOpen()
  assert(api.nvim_buf_get_name(0) == target, notice)
  edit(doc, 16)
  vim.cmd.MarkdownOpen()
  assert(api.nvim_get_current_buf() == source and api.nvim_win_get_cursor(0)[1] == 11, notice)
end)

test("fenced and inline code do not open links", function()
  for _, row in ipairs({ 5, 15 }) do
    notice = nil
    edit(doc, row)
    api.nvim_win_set_cursor(0, { row, 3 })
    vim.cmd.MarkdownOpen()
    assert(api.nvim_get_current_buf() == source and notice, row)
  end
end)

test("links stay in the project even through encoded parents and symlinks", function()
  for row = 17, #document do
    notice = nil
    edit(doc, row)
    vim.cmd.MarkdownOpen()
    assert(api.nvim_get_current_buf() == source and notice, document[row])
  end
end)

local function reopen_through_alias(alias, actual, content)
  local file = alias .. "/index.md"
  write(file, content)
  edit(file)
  assert(vim.uv.fs_rename(alias, actual))
  assert(vim.uv.fs_symlink(actual, alias))
  vim.cmd.edit({ bang = true })
  assert(api.nvim_buf_get_name(0) == file and vim.uv.fs_realpath(file) == actual .. "/index.md")
  return api.nvim_get_current_buf()
end

test("a Markdown source opened through an alias uses the real Git root before the working directory", function()
  write(base .. "/outside.txt", "outside\n")
  local original = reopen_through_alias(base .. "/alias", root .. "/linked-docs",
    "[outside](../../outside.txt)\n[inside](../docs/inside.md)\n")
  local cwd = vim.fn.getcwd()
  api.nvim_set_current_dir(base)
  key("<Space>mo")
  api.nvim_set_current_dir(cwd)
  assert(api.nvim_get_current_buf() == original and notice, "link escaped the real Git root")
  api.nvim_win_set_cursor(0, { 2, 0 })
  key("<Space>mo")
  assert(api.nvim_buf_get_name(0) == root .. "/docs/inside.md")
end)

test("a symlink to a Markdown file in another Git root cannot open siblings of the alias", function()
  local alias = base .. "/source.md"
  write(root .. "/docs/direct.md", "[outside](sibling.txt)\n")
  write(base .. "/sibling.txt", "outside\n")
  assert(vim.uv.fs_symlink(root .. "/docs/direct.md", alias))
  local original = edit(alias)
  assert(api.nvim_buf_get_name(original) == alias)
  key("<Space>mo")
  assert(api.nvim_get_current_buf() == original and notice, "file alias escaped the source Git root")
end)

test("a Markdown alias cannot discard the original Git boundary", function()
  local other = base .. "/other"
  git("init", "-b", "main", other)
  local original = reopen_through_alias(root .. "/foreign", other .. "/docs", "[sibling](sibling.md)\n")
  write(other .. "/docs/sibling.md", "sibling\n")
  key("<Space>mo")
  assert(api.nvim_get_current_buf() == original and notice, "link escaped the original Git root")
end)

test("opening a link preserves unsaved edits", function()
  edit(doc, 13)
  api.nvim_buf_set_lines(source, -1, -1, true, { "# New unsaved title" })
  assert(#pick("<Space>mt", 4) == 4)
  assert(api.nvim_win_get_cursor(0)[1] == #document + 1)
  api.nvim_win_set_cursor(0, { 13, 0 })
  key("<Space>mo")
  assert(api.nvim_buf_get_name(0) == root .. "/docs/inside.md", notice)
  assert(vim.bo[source].modified and not read(doc):find("unsaved", 1, true))
end)

test("Lua symbols include declarations and methods but omit calls and comments", function()
  local file = root .. "/symbols.lua"
  write(file, table.concat({ "local function first() end", "function T:name() end", "function T.run() end",
    "local assigned = function() end", "-- function commented() end", "first()", "" }, "\n"))
  edit(file)
  local labels = pick("<Space>fs", 2)
  assert(#labels == 4 and labels[2]:find("T:name", 1, true) and labels[4]:find("assigned", 1, true), vim.inspect(labels))
  assert(api.nvim_win_get_cursor(0)[1] == 2)
end)

test("scope view follows nested Lua declarations and restores local options", function()
  local file = root .. "/src/scope %var.lua"
  write(file, "local function outer()\n  local function nested()\n    return 42\n  end\n  return nested()\nend\n")
  edit(file, 3)
  local old_bar, old_list, old_chars = vim.wo.winbar, vim.wo.list, vim.wo.listchars
  vim.cmd.ScopeToggle()
  local function header()
    return api.nvim_eval_statusline(vim.wo.winbar, { use_winbar = true }).str
  end
  assert(header():find("scope %var.lua", 1, true) and header():find("outer", 1, true) and header():find("nested", 1, true), header())
  assert(vim.wo.list and vim.wo.listchars:find("leadmultispace", 1, true))
  api.nvim_win_set_cursor(0, { 5, 0 })
  api.nvim_exec_autocmds("CursorMoved", {})
  assert(header():find("outer", 1, true) and not header():find("nested", 1, true), header())
  vim.cmd.ScopeToggle()
  assert(vim.wo.winbar == old_bar and vim.wo.list == old_list and vim.wo.listchars == old_chars)
  vim.cmd.ScopeToggle()
  edit(root .. "/symbols.lua")
  assert(vim.wo.winbar == old_bar and vim.wo.listchars == old_chars and not vim.bo.modified)
  vim.cmd.ScopeToggle()
  vim.cmd.vsplit()
  local copied = vim.wo.winbar ~= old_bar or vim.wo.listchars ~= old_chars
  vim.cmd.close()
  assert(not copied and vim.wo.winbar == old_bar and vim.wo.listchars == old_chars, "scope leaked to a split")
end)

test("indent guides remain valid when box drawing characters use two cells", function()
  edit(root .. "/symbols.lua")
  local previous = vim.fn.getcellwidths()
  vim.fn.setcellwidths({ { 0x2502, 0x2502, 2 } })
  local ok, err = pcall(vim.cmd.ScopeToggle)
  local shown = vim.wo.listchars:find("leadmultispace:|", 1, true)
  vim.fn.setcellwidths(previous)
  vim.cmd.ScopeToggle()
  assert(ok and shown, err or vim.wo.listchars)
end)

test("whitespace cues skip insert mode and leave the buffer untouched", function()
  local file = root .. "/white.txt"
  write(file, "text  \nspace　here\n")
  edit(file)
  local function active()
    return vim.iter(vim.fn.getmatches()):any(function(item) return item.group == "ReaderWhitespace" end)
  end
  vim.cmd.WhitespaceToggle()
  assert(active())
  local during
  api.nvim_create_autocmd("ModeChanged", { once = true, pattern = "n:i", callback = function() during = active() end })
  key("i<C-C>")
  assert(during == false and active())
  vim.cmd.WhitespaceToggle()
  assert(not active() and not vim.bo.modified)
end)

test("C symbols include structure and pointer-returning function definitions", function()
  local file = root .. "/symbols.c"
  write(file, "struct Named { int x; };\nint prototype(void);\nchar *create(void) { return 0; }\n")
  edit(file)
  local labels = pick("<Space>fs", 2)
  assert(#labels == 2 and labels[1]:find("Named", 1, true) and labels[2]:find("create", 1, true), vim.inspect(labels))
  assert(api.nvim_win_get_cursor(0)[1] == 3)
end)

test("Vim script symbols omit calls and keep function declarations", function()
  local file = root .. "/symbols.vim"
  write(file, "function! ShowMessage()\n  echo 'hello'\nendfunction\ncall ShowMessage()\n")
  edit(file)
  local labels = pick("<Space>fs", 1)
  assert(#labels == 1 and labels[1]:find("ShowMessage", 1, true), vim.inspect(labels))
  assert(api.nvim_win_get_cursor(0)[1] == 1)
end)

test("missing parsers and oversized buffers preserve explicit editing and saving", function()
  local file = root .. "/ordinary.unknown"
  write(file, "initial\n")
  edit(file)
  vim.bo.filetype = "reader_no_parser"
  local winbar = vim.wo.winbar
  vim.cmd.ScopeToggle()
  assert(notice and notice:find("parser", 1, true) and vim.wo.winbar == winbar)
  notice = nil
  key("<Space>fs")
  assert(notice and notice:find("parser", 1, true), notice)
  api.nvim_buf_set_lines(0, 0, -1, true, { "edited" })
  assert(read(file) == "initial\n" and vim.bo.modified)
  vim.cmd.write()
  assert(read(file) == "edited\n")
  notice = nil
  vim.bo.filetype = "lua"
  api.nvim_buf_set_lines(0, 0, -1, true, { string.rep("x", 1024 * 1024 + 1) })
  vim.cmd.ReaderSymbols()
  assert(notice and notice:find("too large", 1, true) and vim.bo.modified)
end)

test("attached Neovim selects headings and historical versions with the built-in picker", function()
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE", doc }, { rpc = true })
  assert(child > 0)
  local pid = vim.fn.jobpid(child)
  local function request(method, ...) return vim.rpcrequest(child, method, ...) end
  local function lua(code, ...) return request("nvim_exec_lua", code, { ... }) end
  local function wait(code)
    assert(vim.wait(4000, function()
      return not request("nvim_get_mode").blocking and lua(code) == true
    end, 10), code)
  end
  local function choose(keys, index)
    request("nvim_input", keys)
    assert(vim.wait(3000, function()
      local mode = request("nvim_get_mode")
      return mode.blocking or mode.mode == "c"
    end, 10), "picker missing for " .. keys)
    request("nvim_input", index .. "<CR>")
  end
  local ok, err = pcall(function()
    request("nvim_ui_attach", 110, 35, { rgb = true })
    wait("return vim.v.vim_did_enter == 1 and vim.bo.filetype == 'markdown'")
    choose("<Space>mt", 2)
    wait("return vim.api.nvim_win_get_cursor(0)[1] == 8")
    lua([[local b = vim.fn.bufadd(...); vim.fn.bufload(b); vim.api.nvim_set_current_buf(b)]], path)
    choose("<Space>gh", 3)
    wait("return vim.bo.readonly and vim.api.nvim_buf_get_lines(0, 1, 2, true)[1] == 'second'")
    request("nvim_input", "q")
    wait("return vim.bo.buftype == '' and vim.bo.modifiable")
    local history = lua("return vim.api.nvim_exec2('messages', {output=true}).output")
    assert(not history:find("stack traceback", 1, true), history)
  end)
  pcall(vim.rpcnotify, child, "nvim_command", "qa!")
  if vim.fn.jobwait({ child }, 1000)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
  assert(ok, err)
end)

if vim.fn.executable("jj") == 1 then
  test("jj previews saved changes and operations without snapshotting new edits", function()
    local repo = base .. "/jj $HOME repo"
    local file = repo .. "/jj.txt"
    vim.fn.mkdir(repo, "p")
    local config = base .. "/jj-test.toml"
    write(config, '[user]\nname = "Test"\nemail = "reader@example.invalid"\n[signing]\nbehavior = "drop"\n')
    local before = vim.env.JJ_CONFIG
    vim.env.JJ_CONFIG = config
    local function jj(...)
      local result = vim.system({ "jj", "--no-pager", "--color", "never", ... }, { cwd = repo }):wait()
      assert(result.code == 0, result.stderr)
      return result.stdout
    end
    jj("git", "init", "--colocate")
    write(file, "saved for review\n")
    jj("status")
    write(file, "unsnapped\n")
    local op = jj("--ignore-working-copy", "op", "log", "--no-graph", "--limit", "1", "-T", "id")
    edit(file)
    local old_select = vim.ui.select
    select_item(function(items) return items[1] end)
    local content = preview(function() vim.cmd.JjChanges() end)
    assert(content:find("saved for review", 1, true) and not content:find("unsnapped", 1, true), content)
    content = preview(function() vim.cmd.JjOperations() end)
    assert(content:find(op:sub(1, 10), 1, true), content)
    vim.ui.select = old_select
    assert(jj("--ignore-working-copy", "op", "log", "--no-graph", "--limit", "1", "-T", "id") == op)
    vim.env.JJ_CONFIG = before
  end)
end

if failures > 0 then vim.cmd("cquit 1") end
print(tostring(passed) .. " reader tests passed")
vim.cmd("qa!")
