local function fail(message)
  io.stderr:write(message .. "\n")
  vim.cmd("cquit 1")
end

if vim.fn.exists(":Explorer") ~= 2 or vim.fn.exists(":ExplorerReveal") ~= 2 then
  fail("FAIL: explorer commands are not registered")
end

local explorer = require("config.explorer")
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR))
local root = base .. "/tree '$USER space"
local main = root .. "/src/nested/main.lua"
local odd = root .. "/odd '$HOME :\tline\nname.lua"
local passed, failures, notices = 0, 0, {}
vim.notify = function(message) notices[#notices + 1] = message end
vim.o.columns, vim.o.lines = 110, 36

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
end

write(root .. "/.git/HEAD", "ref: refs/heads/main\n")
write(root .. "/.gitignore", "ignored.txt\n")
write(root .. "/ignored.txt", "ignored by search, visible in explorer\n")
write(root .. "/.hidden/inside.txt", "hidden\n")
write(root .. "/README.md", "project root\n")
write(main, "local value = 1 -- 日本語\n")
write(odd, "literal filename\n")
vim.fn.mkdir(root .. "/empty", "p")
assert(vim.uv.fs_symlink(root .. "/src", root .. "/link-dir"))
assert(vim.uv.fs_symlink(root, root .. "/src/loop"))
assert(vim.uv.fs_symlink(root .. "/absent", root .. "/broken-link"))
vim.api.nvim_cmd({ cmd = "cd", args = { base } }, {})

local function sidebar()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "explorer" then return { win = win, buf = buf } end
  end
end

local function lines(view)
  return vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
end

local function find(view, text)
  for i, line in ipairs(lines(view)) do
    if line:find(text, 1, true) then return i end
  end
end

local function wait_for(fn, message)
  assert(vim.wait(4000, fn, 10), message)
end

local function key(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end

local function choose(view, text)
  wait_for(function() return find(view, text) end, "entry not shown: " .. text)
  vim.api.nvim_set_current_win(view.win)
  vim.api.nvim_win_set_cursor(view.win, { find(view, text), 0 })
end

local function start(opts)
  local buf = vim.fn.bufadd(main)
  vim.fn.bufload(buf)
  vim.api.nvim_set_current_buf(buf)
  local origin = vim.api.nvim_get_current_win()
  if opts then explorer.open(opts) else key("<Space>e") end
  local view = assert(sidebar(), "sidebar did not open")
  wait_for(function() return find(view, "src/") end, "root entries did not load")
  return view, origin
end

local function test(name, fn)
  vim.cmd.tabnew()
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("ok - " .. name)
  else
    failures = failures + 1
    io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n")
    local view = sidebar()
    if view then io.stderr:write(table.concat(lines(view), "\n"):sub(1, 3000) .. "\n") end
    if #notices > 0 then io.stderr:write("last notice: " .. notices[#notices] .. "\n") end
  end
  while #vim.api.nvim_list_tabpages() > 1 do vim.cmd("tabclose!") end
end

test("toggle opens a left sidebar at the current file's literal Git root", function()
  local view, origin = start()
  assert(vim.api.nvim_win_get_position(view.win)[2] == 0)
  assert(vim.api.nvim_win_get_position(origin)[2] > 0)
  assert(vim.b[view.buf].explorer_root == root)
  assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(origin)) == main)
  assert(not find(view, "main.lua"), "directories should initially be collapsed")
  assert(not find(view, ".git/") and find(view, "ignored.txt"))
  key("<Space>e")
  assert(not sidebar() and vim.api.nvim_get_current_win() == origin)
  assert(not vim.api.nvim_buf_is_valid(view.buf))
end)

test("directory navigation expands, collapses and selects the parent", function()
  local view = start()
  choose(view, "src/"); key("l")
  choose(view, "nested/"); key("<CR>")
  choose(view, "main.lua"); key("h")
  assert(vim.api.nvim_get_current_line():find("nested/", 1, true))
  key("h")
  assert(not find(view, "main.lua") and find(view, "nested/"))
  key("h")
  assert(vim.api.nvim_get_current_line():find("src/", 1, true))
end)

test("reveal expands ancestors and keeps the exact current file selected", function()
  local view, origin = start()
  vim.api.nvim_set_current_win(origin)
  key("<Space>E")
  wait_for(function() return vim.api.nvim_get_current_line():find("main.lua", 1, true) end, "current file was not revealed")
  assert(vim.api.nvim_get_current_win() == view.win)
end)

test("opening a file preserves the tree and unsaved edits in the origin", function()
  local view, origin = start()
  local original = vim.api.nvim_win_get_buf(origin)
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "keep unsaved" })
  choose(view, "README.md"); key("<CR>")
  assert(vim.api.nvim_get_current_win() == origin)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md")
  assert(sidebar() and vim.bo[original].modified)
  assert(vim.fn.readfile(main)[1] == "local value = 1 -- 日本語")
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "local value = 1 -- 日本語" })
  vim.bo[original].modified = false
end)

test("control characters and environment syntax in filenames stay literal", function()
  local view = start()
  choose(view, "odd '$HOME :\\tline\\nname.lua")
  key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == odd)
  assert(vim.api.nvim_get_current_line() == "literal filename")
end)

test("vertical and horizontal splits target the editing window", function()
  local view, origin = start()
  for _, action in ipairs({ "<C-v>", "<C-x>" }) do
    choose(view, "README.md")
    local before = #vim.api.nvim_tabpage_list_wins(0)
    key(action)
    assert(#vim.api.nvim_tabpage_list_wins(0) == before + 1)
    assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(origin)) == main)
    assert(vim.bo[view.buf].filetype == "explorer")
    vim.cmd.close()
  end
end)

test("opening a new tab leaves the original tab and tree intact", function()
  local view = start()
  local original_tab = vim.api.nvim_get_current_tabpage()
  choose(view, "README.md"); key("<C-t>")
  assert(vim.api.nvim_get_current_tabpage() ~= original_tab)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md")
  vim.api.nvim_set_current_tabpage(original_tab)
  assert(sidebar().win == view.win)
end)

test("hidden entries can be toggled and an empty directory can be expanded", function()
  local view = start()
  assert(find(view, ".hidden/"))
  key(".")
  assert(not find(view, ".hidden/") and find(view, "README.md"))
  key(".")
  assert(find(view, ".hidden/"))
  choose(view, "empty/"); key("l")
  wait_for(function() return find(view, "empty)") end, "empty directory has no indication")
end)

test("refresh sees new files and keeps expanded directories", function()
  local view = start()
  choose(view, "src/"); key("l")
  choose(view, "nested/")
  write(root .. "/src/added.txt", "new file\n")
  key("R")
  wait_for(function() return find(view, "added.txt") and find(view, "nested/") end, "expanded directory did not refresh")
  assert(vim.api.nvim_get_current_line():find("nested/", 1, true))
end)

test("removed files and broken symlinks report errors without replacing the editor", function()
  write(root .. "/vanishing.txt", "temporary\n")
  local view, origin = start()
  choose(view, "vanishing.txt")
  assert(vim.uv.fs_unlink(root .. "/vanishing.txt"))
  local before = #notices
  key("<CR>")
  assert(#notices > before and vim.api.nvim_win_get_buf(origin) == vim.fn.bufnr(main))
  choose(view, "broken-link")
  before = #notices; key("<CR>")
  assert(#notices > before and sidebar())
end)

test("directory symlinks can expand without following ancestor cycles", function()
  local view = start()
  choose(view, "link-dir/"); key("l")
  choose(view, "loop/")
  local before = #notices
  key("l")
  assert(#notices > before, "ancestor symlink cycle should be reported")
  assert(#lines(view) < 100)
  choose(view, "nested/"); key("l")
  choose(view, "main.lua"); key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == main)
end)

test("search from the sidebar uses its root", function()
  local view, origin = start()
  local received
  local search = require("config.search")
  local previous = search.files
  search.files = function(opts) received = { cwd = opts.cwd, win = vim.api.nvim_get_current_win() } end
  -- Only the process-launching boundary is replaced: assert the requested scope.
  key("<C-p>")
  search.files = previous
  assert(received and received.cwd == root and received.win == origin)
  assert(sidebar().win == view.win)
end)

test("closing the editor first still allows selecting a file and closing the sidebar", function()
  local view, origin = start()
  vim.api.nvim_win_close(origin, true)
  choose(view, "README.md"); key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md" and sidebar())
  local editor = vim.api.nvim_get_current_win()
  vim.api.nvim_win_close(editor, true)
  vim.api.nvim_set_current_win(view.win)
  key("q")
  assert(not sidebar() and #vim.api.nvim_tabpage_list_wins(0) == 1)
  assert(vim.bo.buftype == "" and vim.wo.number and not vim.wo.winfixbuf)
end)

test("closing before a directory scan finishes does not reopen or corrupt the view", function()
  for _ = 1, 5 do
    explorer.open({ cwd = root })
    local view = assert(sidebar())
    vim.api.nvim_win_close(view.win, true)
  end
  vim.wait(50, function() return false end, 10)
  assert(not sidebar())
  local view = start()
  assert(find(view, "README.md"))
end)

test("tabs keep independent roots and closing one tree leaves the other intact", function()
  local first = start()
  local first_tab = vim.api.nvim_get_current_tabpage()
  vim.cmd.tabnew()
  explorer.open({ cwd = root .. "/src" })
  local second = assert(sidebar())
  wait_for(function() return find(second, "nested/") end, "second tab root did not load")
  assert(first.buf ~= second.buf and vim.b[second.buf].explorer_root == root .. "/src")
  key("q")
  vim.api.nvim_set_current_tabpage(first_tab)
  assert(sidebar().win == first.win and vim.b[first.buf].explorer_root == root)
end)

test("native splits use each tree cursor and closing one leaves the other usable", function()
  local view, origin = start()
  choose(view, "README.md")
  vim.cmd.vsplit()
  local copy = { win = vim.api.nvim_get_current_win(), buf = view.buf }
  choose(copy, "ignored.txt"); key("<CR>")
  assert(vim.api.nvim_get_current_win() == origin)
  assert(vim.api.nvim_buf_get_name(0) == root .. "/ignored.txt")
  assert(vim.api.nvim_buf_get_lines(view.buf, vim.api.nvim_win_get_cursor(view.win)[1] - 1,
    vim.api.nvim_win_get_cursor(view.win)[1], false)[1]:find("README.md", 1, true))
  vim.api.nvim_set_current_win(copy.win); key("q")
  assert(not vim.api.nvim_win_is_valid(copy.win) and vim.api.nvim_win_is_valid(view.win))
  choose(view, "README.md"); key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md")
  vim.api.nvim_set_current_win(view.win); key("q")
  assert(not sidebar())
end)

test("moving the tree to another tab keeps actions and close in that tab", function()
  local view, origin = start()
  local original_tab = vim.api.nvim_get_current_tabpage()
  choose(view, "README.md"); key("<C-w>T")
  local moved_tab = vim.api.nvim_get_current_tabpage()
  assert(moved_tab ~= original_tab)
  key("<CR>")
  assert(vim.api.nvim_get_current_tabpage() == moved_tab and vim.api.nvim_buf_get_name(0) == root .. "/README.md")
  assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(origin)) == main)
  key("<Space>e")
  assert(not sidebar() and vim.api.nvim_get_current_tabpage() == moved_tab)
end)

test("native tab copies remain usable after the source tree closes", function()
  local view, origin = start()
  local original_tab = vim.api.nvim_get_current_tabpage()
  choose(view, "README.md")
  vim.cmd("tab split")
  local copied_tab = vim.api.nvim_get_current_tabpage()
  local copy = assert(sidebar())
  choose(copy, "ignored.txt"); key("<CR>")
  assert(vim.api.nvim_get_current_tabpage() == copied_tab and vim.api.nvim_buf_get_name(0) == root .. "/ignored.txt")
  vim.api.nvim_set_current_tabpage(original_tab)
  vim.api.nvim_set_current_win(view.win); key("q")
  assert(not sidebar() and vim.api.nvim_get_current_win() == origin)
  vim.api.nvim_set_current_tabpage(copied_tab)
  choose(copy, "README.md"); key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == root .. "/README.md")
  key("<Space>e")
  assert(not sidebar())
end)

test("help shows the selected literal full path", function()
  local view = start()
  choose(view, "odd '$HOME :\\tline\\nname.lua"); key("?")
  assert(notices[#notices]:find("Path: " .. require("config.paths").display(odd), 1, true))
end)

test("refresh preserves independent selections in shared tree windows", function()
  local view = start()
  choose(view, "README.md")
  vim.cmd.vsplit()
  local copy = { win = vim.api.nvim_get_current_win(), buf = view.buf }
  choose(copy, "ignored.txt"); key("R")
  wait_for(function() return find(view, "README.md") and find(view, "ignored.txt") end, "refresh did not finish")
  local content = lines(view)
  assert(content[vim.api.nvim_win_get_cursor(view.win)[1]]:find("README.md", 1, true))
  assert(content[vim.api.nvim_win_get_cursor(copy.win)[1]]:find("ignored.txt", 1, true))
end)

test("reveal from a shared tree uses the editor in the current tab", function()
  local view, origin = start()
  local original_tab = vim.api.nvim_get_current_tabpage()
  choose(view, "README.md")
  vim.cmd("tab split")
  local copy = assert(sidebar())
  choose(copy, "ignored.txt"); key("<CR>")
  assert(vim.api.nvim_buf_get_name(0) == root .. "/ignored.txt")
  vim.api.nvim_set_current_tabpage(original_tab)
  assert(vim.api.nvim_get_current_win() == view.win)
  assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(origin)) == main)
  key("<Space>E")
  wait_for(function() return vim.api.nvim_get_current_line():find("main.lua", 1, true) end,
    "reveal used the file from another tab")
end)

test("a directory with many entries is bounded and reports the limit", function()
  local big = base .. "/many-entries"
  for i = 1, 2100 do write(string.format("%s/file-%04d.txt", big, i), "") end
  explorer.open({ cwd = big })
  local view = assert(sidebar())
  wait_for(function() return find(view, "limit") end, "entry limit was not reported")
  assert(#lines(view) < 2050)
  key("q")
end)

test("explicit directories and cwd fallback work outside a Git repository", function()
  local outside = base .. "/outside"
  write(outside .. "/outside.txt", "outside\n")
  vim.api.nvim_cmd({ cmd = "cd", args = { outside } }, {})
  key("<Space>e")
  local view = assert(sidebar())
  wait_for(function() return find(view, "outside.txt") end, "cwd fallback failed")
  assert(vim.b[view.buf].explorer_root == outside)
  key("q")
  vim.cmd("Explorer " .. vim.fn.fnameescape(root))
  view = assert(sidebar())
  wait_for(function() return find(view, "src/") end, "explicit root failed")
  assert(vim.b[view.buf].explorer_root == root)
  vim.api.nvim_cmd({ cmd = "cd", args = { base } }, {})
end)

test("missing roots report an error without changing the window layout", function()
  local count, before = #vim.api.nvim_list_wins(), #notices
  explorer.open({ cwd = base .. "/does-not-exist" })
  assert(not sidebar() and #vim.api.nvim_list_wins() == count and #notices > before)
end)

if failures > 0 then fail(tostring(failures) .. " explorer tests failed") end
print(tostring(passed) .. " explorer tests passed")
vim.cmd("qa!")
