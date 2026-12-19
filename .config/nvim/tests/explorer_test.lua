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

local function selected(view, text)
  return find(view, text) == vim.api.nvim_win_get_cursor(view.win)[1]
end

local function edit(path)
  vim.api.nvim_cmd({ cmd = "edit", args = { path }, magic = { file = false } }, {})
end

local function current_marker(view)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(view.buf, -1, 0, -1, { details = true })) do
    if mark[4].line_hl_group == "ExplorerCurrentFile" then return mark[2] + 1 end
  end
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
  explorer.setup({})
end

test("toggle opens a left sidebar at the current file's literal Git root", function()
  local view, origin = start()
  assert(vim.api.nvim_win_get_position(view.win)[2] == 0)
  assert(vim.api.nvim_win_get_position(origin)[2] > 0)
  assert(vim.b[view.buf].explorer_root == root)
  assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(origin)) == main)
  wait_for(function() return find(view, "main.lua") end, "current file not shown")
  assert(vim.api.nvim_get_current_win() == view.win)
  assert(vim.api.nvim_win_get_cursor(view.win)[1] == find(view, "main.lua"))
  assert(not find(view, ".git/") and find(view, "ignored.txt"))
  key("<Space>e")
  assert(not sidebar() and vim.api.nvim_get_current_win() == origin)
  assert(not vim.api.nvim_buf_is_valid(view.buf))
end)

test("directory navigation expands, collapses and selects the parent", function()
  local view = start()
  choose(view, "src/"); key("h")
  assert(not find(view, "nested/"))
  choose(view, "src/"); key("l")
  choose(view, "nested/"); key("h"); key("<CR>")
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

test("following buffers and editor splits keeps focus and respects manual tree selections", function()
  local view, origin = start()
  wait_for(function() return selected(view, "main.lua") end, "main.lua not revealed")
  assert(current_marker(view) == find(view, "main.lua"))
  assert(vim.api.nvim_get_hl(0, { name = "ExplorerCurrentFile" }).bg)
  choose(view, "src/")
  assert(current_marker(view) == find(view, "main.lua"), "current file followed the tree cursor")
  vim.api.nvim_set_current_win(origin)
  vim.cmd.vsplit()
  local other = vim.api.nvim_get_current_win()
  edit(root .. "/README.md")
  wait_for(function() return selected(view, "README.md") end, "split buffer not followed")
  assert(current_marker(view) == find(view, "README.md") and vim.api.nvim_get_current_win() == other)
  assert(find(view, "main.lua"), "default follow collapsed an expanded folder")
  vim.api.nvim_set_current_win(origin)
  wait_for(function() return selected(view, "main.lua") end, "original split not followed")
  assert(vim.api.nvim_get_current_win() == origin)
  key("<Space>e")
  edit(root .. "/README.md")
  vim.wait(60, function() return false end)
  assert(not sidebar() and vim.api.nvim_get_current_win() == origin, "follow reopened a closed tree")
end)

test("a visible target preserves the scrolled viewport", function()
  local long = base .. "/long tree"
  write(long .. "/.git/HEAD", "ref: refs/heads/main\n")
  for i = 1, 100 do write(("%s/item-%03d.txt"):format(long, i), "item\n") end
  local origin = vim.api.nvim_get_current_win()
  edit(long .. "/item-060.txt"); key("<Space>e")
  local view = assert(sidebar())
  wait_for(function() return selected(view, "item-060.txt") end, "item not revealed")
  vim.cmd("normal! zz")
  vim.api.nvim_set_current_win(origin)
  vim.cmd.redraw()
  local top = vim.fn.getwininfo(view.win)[1].topline
  assert(top > 1)
  edit(long .. "/item-065.txt")
  wait_for(function() return selected(view, "item-065.txt") end, "visible file not followed")
  vim.cmd.redraw()
  assert(vim.fn.getwininfo(view.win)[1].topline == top, "visible follow moved the viewport")
end)

test("hidden, preview, help, float and terminal buffers do not hijack navigation", function()
  local view, origin = start()
  wait_for(function() return selected(view, "main.lua") end, "main.lua not revealed")
  key(".")
  vim.api.nvim_set_current_win(origin)
  edit(root .. "/.hidden/inside.txt")
  vim.wait(40, function() return false end)
  assert(not find(view, ".hidden/") and not current_marker(view))
  key("<Space>E")
  assert(not find(view, ".hidden/") and not explorer.status().hidden)
  vim.api.nvim_set_current_win(origin)
  edit(main)
  wait_for(function() return selected(view, "main.lua") and current_marker(view) end, "main.lua not followed")
  local function check()
    vim.wait(40, function() return false end)
    assert(selected(view, "main.lua") and current_marker(view) == find(view, "main.lua"),
      "followed transient window: " .. vim.bo.buftype .. " " .. vim.api.nvim_buf_get_name(0))
    assert(vim.b[view.buf].explorer_root == root)
  end
  local buf = vim.fn.bufadd(root .. "/README.md")
  vim.fn.bufload(buf)
  local float = vim.api.nvim_open_win(buf, true, { relative = "editor", width = 30, height = 5, row = 2, col = 3 })
  check()
  vim.api.nvim_win_close(float, true)
  vim.api.nvim_cmd({ cmd = "pedit", args = { root .. "/README.md" }, magic = { file = false } }, {})
  vim.cmd.wincmd("P")
  check()
  vim.cmd.close()
  vim.cmd.help("options")
  check()
  vim.cmd.close()
  vim.cmd.new()
  vim.api.nvim_open_term(0, {})
  check()
end)

test("delayed directory reads honor the latest target and subsequent keyboard navigation", function()
  local tree = require("config.explorer.tree")
  local read, pending = tree.read, {}
  local one, two = root .. "/slow-a", root .. "/slow-b"
  write(one .. "/late-a.txt", "a\n"); write(two .. "/late-b.txt", "b\n")
  local view, origin = start()
  wait_for(function() return selected(view, "main.lua") end, "main.lua not revealed")
  tree.read = function(path, done)
    if path == one or path == two then pending[path] = function() read(path, done) end
    else read(path, done) end
  end
  local ok, err = pcall(function()
    vim.api.nvim_set_current_win(origin)
    edit(one .. "/late-a.txt")
    wait_for(function() return pending[one] end, "first read not started")
    edit(two .. "/late-b.txt")
    wait_for(function() return pending[two] end, "second read not started")
    pending[two]()
    wait_for(function() return selected(view, "late-b.txt") end, "newer selection lost")
    pending[one]()
    wait_for(function() return find(view, "late-a.txt") end, "older read did not finish")
    assert(selected(view, "late-b.txt") and vim.api.nvim_get_current_win() == origin)
    pending = {}
    vim.api.nvim_set_current_win(view.win); key("R")
    wait_for(function() return pending[two] end, "refresh did not start")
    choose(view, "README.md")
    pending[two](); pending[one]()
    wait_for(function() return find(view, "late-b.txt") end, "refresh did not finish")
    assert(selected(view, "README.md"), "late refresh overrode user navigation")
  end)
  tree.read = read
  assert(ok, err)
end)

test("automatic collapse keeps manual folders and explicit reveal overrides disabled expansion", function()
  write(root .. "/manual/file.txt", "manual\n")
  explorer.setup({ follow = { auto_collapse = true } })
  local view, origin = start()
  wait_for(function() return selected(view, "main.lua") end, "main.lua not revealed")
  choose(view, "manual/"); key("l")
  wait_for(function() return find(view, "file.txt") end, "manual expansion missing")
  vim.api.nvim_set_current_win(origin)
  edit(root .. "/README.md")
  wait_for(function() return selected(view, "README.md") end, "README not followed")
  assert(find(view, "file.txt") and not find(view, "main.lua"), "wrong folders collapsed")
  explorer.setup({ follow = { auto_expand = false, highlight_current = false } })
  edit(main)
  vim.wait(40, function() return false end)
  assert(not find(view, "main.lua") and not current_marker(view))
  key("<Space>E")
  wait_for(function() return selected(view, "main.lua") end, "explicit reveal failed")
  assert(not current_marker(view))
  explorer.setup({ follow = { enabled = false } })
  vim.api.nvim_set_current_win(origin)
  edit(root .. "/README.md")
  vim.wait(40, function() return false end)
  assert(selected(view, "main.lua"), "disabled follow moved the cursor")
end)

test("switching repositories respects change_root and maps symlinked file parents in either direction", function()
  local repo = base .. "/other-repo"
  local real, alias = repo .. "/.config/nvim", base .. "/home/.config/nvim"
  write(repo .. "/.git/HEAD", "ref: refs/heads/main\n")
  write(real .. "/init.lua", "return {}\n"); write(real .. "/lua/extra.lua", "return 1\n")
  vim.fn.mkdir(vim.fs.dirname(alias), "p")
  assert(vim.uv.fs_symlink(real, alias))
  local view, origin = start()
  wait_for(function() return selected(view, "main.lua") end, "main.lua not revealed")
  vim.api.nvim_set_current_win(origin)
  explorer.setup({ follow = { change_root = false } })
  edit(alias .. "/init.lua")
  vim.wait(40, function() return false end)
  assert(vim.b[view.buf].explorer_root == root and not current_marker(view))
  explorer.setup({})
  edit(main); edit(alias .. "/init.lua")
  wait_for(function() return selected(view, "init.lua") end, "alias was not followed")
  assert(vim.b[view.buf].explorer_root == repo)
  explorer.open({ cwd = alias })
  vim.api.nvim_set_current_win(origin)
  edit(real .. "/lua/extra.lua")
  wait_for(function() return selected(view, "extra.lua") end, "physical target was not followed")
  assert(vim.b[view.buf].explorer_root == alias and vim.api.nvim_get_current_win() == origin)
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
