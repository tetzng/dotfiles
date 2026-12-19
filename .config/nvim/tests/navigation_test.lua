local api = vim.api
local root = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/navigation tests"
vim.fn.mkdir(root, "p")
local passed, failures = 0, 0
local notices = {}
vim.notify = function(message) notices[#notices + 1] = message end

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end

local function keys(sequence)
  api.nvim_feedkeys(api.nvim_replace_termcodes(sequence, true, false, true), "xt", false)
end

local function edit(name)
  local path = root .. "/" .. name
  vim.fn.writefile({ "line one", "line two", "line three", "line four" }, path)
  api.nvim_cmd({ cmd = "edit", args = { path } }, {})
  return api.nvim_get_current_buf()
end

test("normal startup restores the saved cursor and respects an explicit line or pattern", function()
  local path = root .. "/reopen me.txt"
  vim.fn.writefile({ "one", "two", "three", "four", "five" }, path)
  local function child(destination, save)
    local args = { vim.v.progpath, "--headless", "-n", "-i", root .. "/navigation.shada",
      "--cmd", "set shada='100,<50,s10,h" }
    if destination then args[#args + 1] = destination end
    args[#args + 1] = path
    if save then
      vim.list_extend(args, { "-c", [[lua vim.api.nvim_buf_set_lines(0,3,4,false,{"edited four"}); vim.cmd.write(); vim.api.nvim_win_set_cursor(0,{4,3})]] })
    end
    vim.list_extend(args, { "-c", [[lua vim.schedule(function()
      io.write(vim.fn.stdpath("config") .. "|" .. vim.fn.line(".") .. "|" .. vim.fn.col("."))
      vim.cmd("qa!")
    end)]] })
    local result = vim.system(args, { timeout = 5000, text = true }):wait()
    assert(result.code == 0 and not result.stderr:find("Error", 1, true), result.stderr)
    return result.stdout
  end
  local config = vim.fn.stdpath("config")
  assert(child(nil, true) == config .. "|4|4")
  assert(vim.fn.readfile(path)[4] == "edited four")
  local restored = child()
  assert(restored == config .. "|4|4", restored)
  assert(child("+2") == config .. "|2|1")
  assert(child("+/three") == config .. "|3|1")
end)

test("quickfix toggle and the built-in next and previous keys keep exact destinations", function()
  local buf = edit("quickfix")
  vim.fn.setqflist({}, "r")
  keys(" q")
  assert(vim.bo.buftype == "" and notices[#notices]:find("empty", 1, true))
  vim.fn.setqflist({ { bufnr = buf, lnum = 2, col = 2 }, { bufnr = buf, lnum = 4, col = 3 } }, "r")
  keys(" q")
  assert(vim.bo.buftype == "quickfix")
  keys(" q")
  assert(vim.api.nvim_get_current_buf() == buf)
  keys("]q")
  assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 4, 2 }))
  keys("[q")
  assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 2, 1 }))
end)

local function closed(buf)
  return not api.nvim_buf_is_loaded(buf) and vim.fn.buflisted(buf) == 0
end

for _, mapping in ipairs({ " bd", " bo" }) do
  test("Space" .. mapping .. " retains local marks and the position unless a line is specified", function()
    local keep = edit("keep open")
    local buf = edit("remember" .. mapping)
    local path = api.nvim_buf_get_name(buf)
    keys("2Gma4G")
    api.nvim_win_set_cursor(0, { 4, 3 })
    if mapping == " bo" then api.nvim_set_current_buf(keep) end
    keys(mapping)
    assert(closed(buf) and api.nvim_get_current_buf() == keep)
    api.nvim_cmd({ cmd = "edit", args = { path } }, {})
    assert(vim.deep_equal(api.nvim_buf_get_mark(0, "a"), { 2, 0 }))
    assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 4, 3 }))
    if mapping == " bo" then api.nvim_set_current_buf(keep) end
    keys(mapping)
    vim.cmd("edit +2 " .. vim.fn.fnameescape(path))
    assert(api.nvim_win_get_cursor(0)[1] == 2)
  end)
end

test("close mappings preserve jumps when jumpoptions keeps unloaded buffers", function()
  local options = vim.o.jumpoptions
  vim.opt.jumpoptions:remove("clean")
  for _, mapping in ipairs({ " bd", " bo" }) do
    local keep = edit("jump keeper")
    local buf = edit("jump target" .. mapping)
    keys("2G4G")
    if mapping == " bo" then api.nvim_set_current_buf(keep) end
    keys(mapping)
    local jumps = vim.fn.getjumplist()[1]
    assert(vim.iter(jumps):any(function(jump) return jump.bufnr == buf and jump.lnum == 2 end), vim.inspect(jumps))
  end
  vim.o.jumpoptions = options
end)

test("buffer close preserves every split and refuses dirty and pinned targets", function()
  local previous = edit("replacement")
  local target = edit("close me")
  vim.cmd.vsplit()
  local layout = vim.fn.winlayout()
  local left, right = unpack(api.nvim_tabpage_list_wins(0))
  api.nvim_buf_set_lines(target, 0, 1, false, { "unsaved" })
  keys(" bd")
  assert(api.nvim_get_current_buf() == target and vim.bo.modified and api.nvim_get_current_line() == "unsaved")
  assert(vim.fn.readfile(root .. "/close me")[1] == "line one")
  vim.cmd.write()
  vim.wo[left].winfixbuf = true
  keys(" bd")
  assert(api.nvim_win_get_buf(left) == target and api.nvim_win_get_buf(right) == target)
  vim.wo[left].winfixbuf = false
  keys(" bd")
  assert(closed(target))
  assert(api.nvim_win_get_buf(left) == previous and api.nvim_win_get_buf(right) == previous)
  assert(vim.deep_equal(vim.fn.winlayout(), layout))
  vim.cmd.only()
end)

test("close others preserves dirty and special buffers and all windows", function()
  local dirty = edit("unsaved")
  api.nvim_buf_set_lines(dirty, 0, 1, false, { "don't discard" })
  local other = edit("other")
  local scratch = api.nvim_create_buf(true, true)
  vim.cmd.vsplit()
  local current = edit("current")
  local layout = vim.fn.winlayout()
  keys(" bo")
  assert(closed(other) and api.nvim_buf_is_valid(scratch))
  assert(vim.bo[dirty].modified and api.nvim_buf_get_lines(dirty, 0, 1, false)[1] == "don't discard")
  assert(vim.fn.readfile(root .. "/unsaved")[1] == "line one")
  assert(vim.deep_equal(layout, vim.fn.winlayout()))
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do assert(api.nvim_win_get_buf(win) == current) end
  api.nvim_buf_delete(dirty, { force = true })
  api.nvim_buf_delete(scratch, {})
  keys(" bd")
  assert(closed(current) and vim.bo.buflisted and api.nvim_buf_get_name(0) == "")
  assert(vim.deep_equal(layout, vim.fn.winlayout()))
  vim.cmd.only()
end)

test("only prose wraps by default and the cursor line follows the active editor", function()
  for _, name in ipairs({ "readme.md", "notes.txt", "log.log", "data.json", "code.lua" }) do
    edit(name)
    local prose = name == "readme.md" or name == "notes.txt"
    assert(vim.wo.wrap == prose and vim.wo.linebreak == prose, name)
  end
  local first = api.nvim_get_current_win()
  vim.cmd.vsplit()
  local second = api.nvim_get_current_win()
  assert(vim.wo.cursorline and not vim.wo[first].cursorline)
  vim.cmd.wincmd("p")
  assert(vim.wo.cursorline and not vim.wo[second].cursorline)
  vim.cmd.only()
  local text = edit("manual.txt")
  vim.wo[0][0].wrap = false
  local other = edit("other.lua")
  api.nvim_set_current_buf(text)
  assert(not vim.wo.wrap, "the chosen wrap setting was lost")
  vim.cmd.ReadingToggle()
  local inactive = api.nvim_open_win(other, false, { split = "right" })
  assert(vim.wo.cursorline and not vim.wo[inactive].cursorline)
  assert(vim.wo[inactive].number and not vim.wo[inactive].wrap)
  vim.cmd.ReadingToggle()
  vim.cmd.only()
end)

test("prose defaults preserve independent wrap choices when a file is revisited across splits", function()
  local first = api.nvim_get_current_win()
  local notes = edit("split notes.txt")
  vim.cmd("setlocal nowrap nolinebreak")
  edit("split code.lua")
  vim.cmd.vsplit()
  local second = api.nvim_get_current_win()
  api.nvim_set_current_buf(notes)
  assert(vim.wo.wrap and vim.wo.linebreak)
  api.nvim_set_current_win(first)
  api.nvim_set_current_buf(notes)
  local kept = not vim.wo.wrap and not vim.wo.linebreak
  assert(vim.wo[second].wrap and vim.wo[second].linebreak)
  vim.cmd.only()
  assert(kept, "the second split reset the first split's settings")
end)

test("relative numbers return after Esc or Ctrl-C leaves Insert or Replace mode", function()
  edit("numbers.txt")
  assert(vim.wo.number and not vim.wo.relativenumber)
  vim.cmd.RelativeNumberToggle()
  assert(vim.wo.number and vim.wo.relativenumber)
  for _, sequence in ipairs({ "i<Esc>", "i<C-C>", "R<Esc>", "R<C-C>" }) do
    local absolute
    api.nvim_create_autocmd("InsertEnter", { once = true, callback = function()
      absolute = vim.wo.number and not vim.wo.relativenumber
    end })
    keys(sequence)
    assert(absolute and vim.wo.number and vim.wo.relativenumber, sequence)
    assert(vim.w.reader_relative == nil, sequence .. " left stale numbering state")
  end
  vim.cmd.RelativeNumberToggle()
  keys("i<Esc>i<C-C>")
  assert(vim.wo.number and not vim.wo.relativenumber)
end)

test("reading view restores local options in each split and on buffer changes", function()
  local buf = edit("reading.lua")
  vim.wo[0][0].signcolumn = "yes"
  vim.cmd.RelativeNumberToggle()
  local function restored()
    return vim.wo.number and vim.wo.relativenumber and vim.wo.signcolumn == "yes"
      and not vim.wo.wrap and not vim.wo.linebreak and vim.wo.list
  end
  assert(restored())
  vim.cmd.ReadingToggle()
  assert(not vim.wo.number and not vim.wo.relativenumber and not vim.wo.list)
  assert(vim.wo.signcolumn == "no" and vim.wo.wrap and vim.wo.linebreak)
  vim.cmd.vsplit()
  vim.cmd.ReadingToggle()
  assert(restored())
  vim.cmd.close()
  assert(not vim.wo.number and vim.wo.wrap)
  local sibling = api.nvim_open_win(api.nvim_create_buf(true, false), false, { split = "below" })
  api.nvim_set_current_win(sibling)
  vim.cmd.ReadingToggle()
  assert(not vim.wo.number and vim.wo.wrap)
  vim.cmd.close()
  vim.cmd.ReadingToggle()
  edit("another.lua")
  assert(vim.wo.number and not vim.wo.wrap and vim.wo.list)
  api.nvim_set_current_buf(buf)
  assert(restored() and not vim.bo.modified)
  vim.cmd.RelativeNumberToggle()
end)

test("search and half-page motions center results and Esc clears the highlight", function()
  local buf = edit("motions.txt")
  local lines = {}
  for i = 1, 240 do lines[i] = i % 40 == 0 and "needle" or "other" end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local function centered()
    return math.abs(vim.fn.winline() - api.nvim_win_get_height(0) / 2) <= 1
  end
  keys("/needle<CR>2n")
  assert(vim.fn.line(".") == 120 and centered())
  keys("N")
  assert(vim.fn.line(".") == 80 and centered())
  keys("zt<C-d>")
  assert(vim.fn.line(".") > 80 and centered())
  keys("zb<C-u>")
  assert(vim.fn.line(".") == 80 and centered())
  assert(vim.v.hlsearch == 1)
  keys("<Esc>")
  assert(vim.v.hlsearch == 0 and vim.fn.getreg("/") == "needle")
end)

test("yanks briefly highlight the copied text without changing it", function()
  local buf = edit("copy.txt")
  local function highlighted()
    for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
      if mark[4].hl_group == "IncSearch" then return true end
    end
    return false
  end
  local clipboard = vim.o.clipboard
  vim.o.clipboard = ""
  keys('"ayy')
  vim.o.clipboard = clipboard
  assert(vim.fn.getreg("a") == "line one\n" and highlighted() and not vim.bo.modified)
  assert(vim.wait(600, function() return not highlighted() end, 10))
end)

test("scratch windows retain local options, search behavior and Esc mappings", function()
  edit("normal.txt")
  local scratch = api.nvim_create_buf(false, true)
  local win = api.nvim_open_win(scratch, true, { split = "below" })
  local opts = vim.wo[win][0]
  opts.number, opts.cursorline, opts.wrap = false, false, false
  opts.scrolloff = 0
  vim.bo.filetype = "text"
  vim.cmd.RelativeNumberToggle()
  vim.cmd.ReadingToggle()
  vim.cmd.wincmd("p")
  api.nvim_set_current_win(win)
  assert(not opts.number and not opts.relativenumber and not opts.cursorline and not opts.wrap)
  api.nvim_buf_set_lines(scratch, 0, -1, false, vim.fn["repeat"]({ "match" }, 100))
  api.nvim_win_set_cursor(win, { 50, 0 })
  keys("zt/match<CR>n")
  assert(vim.fn.line(".") == 52 and vim.fn.winline() < api.nvim_win_get_height(win) / 2)
  local closed
  vim.keymap.set("n", "<Esc>", function() closed = true; vim.cmd.close() end, { buffer = scratch })
  keys("<Esc>")
  assert(closed and not api.nvim_win_is_valid(win))
end)

test("zoom restores nested split sizes and discards stale layouts", function()
  vim.cmd.vsplit()
  vim.cmd.split()
  local sizes = vim.fn.winrestcmd()
  local width, height = api.nvim_win_get_width(0), api.nvim_win_get_height(0)
  keys(" wz")
  assert(api.nvim_win_get_width(0) > width and api.nvim_win_get_height(0) > height)
  keys(" wz")
  assert(sizes == vim.fn.winrestcmd(), vim.fn.winrestcmd())
  keys(" wz")
  vim.cmd.close()
  local changed = vim.fn.winrestcmd()
  keys(" wz")
  assert(vim.t.reader_zoom == nil and changed == vim.fn.winrestcmd())
end)

test("explicit sessions restore mixed splits in a new tab and keep unsaved edits", function()
  vim.cmd.only()
  vim.fn.mkdir(root .. "/.git", "p")
  local path = root .. "/first | $HOME"
  vim.fn.writefile({ "one", "two", "three" }, path)
  local first = vim.fn.bufadd(path)
  vim.bo[first].buflisted = true
  api.nvim_set_current_buf(first)
  api.nvim_win_set_cursor(0, { 3, 1 })
  vim.cmd.vsplit()
  edit("second")
  vim.cmd.split()
  local last = edit("third")
  api.nvim_win_set_cursor(0, { 2, 2 })
  local function state()
    local function collect(node)
      if node[1] == "leaf" then return { api.nvim_win_get_buf(node[2]), api.nvim_win_get_cursor(node[2]) } end
      return { node[1], vim.tbl_map(collect, node[2]) }
    end
    return collect(vim.fn.winlayout())
  end
  local before = state()
  vim.cmd.ReaderSessionSave()
  vim.cmd.only()
  api.nvim_buf_set_lines(first, 0, 1, false, { "local change" })
  local tab = api.nvim_get_current_tabpage()
  vim.fn.mkdir(root .. "/subdir", "p")
  vim.cmd.lcd(vim.fn.fnameescape(root .. "/subdir"))
  vim.cmd.enew()
  vim.cmd.ReaderSessionRestore()
  assert(api.nvim_get_current_tabpage() ~= tab)
  assert(vim.deep_equal(before, state()), vim.inspect(state()))
  assert(api.nvim_get_current_buf() == last and vim.bo[first].modified)
  vim.cmd.tabclose()
  assert(api.nvim_get_current_tabpage() == tab and vim.bo[first].modified)
end)

test("unsafe destinations cannot replace a saved session or be restored via symlinks", function()
  local buf = edit("replace me")
  local path = api.nvim_buf_get_name(buf)
  vim.cmd.ReaderSessionSave()
  edit(".env.test")
  vim.cmd.ReaderSessionSave()
  assert(notices[#notices]:find("No eligible"))
  vim.cmd.ReaderPin()
  assert(notices[#notices]:find("Cannot pin"))
  local tab = api.nvim_get_current_tabpage()
  assert(vim.uv.fs_unlink(path))
  assert(vim.uv.fs_symlink(root .. "/.env.test", path))
  vim.cmd.ReaderSessionRestore()
  assert(tab == api.nvim_get_current_tabpage() and notices[#notices]:find("unavailable"))
end)

print(("%d navigation tests passed"):format(passed))
if failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
