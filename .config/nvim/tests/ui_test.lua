local failures, passed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("ok - " .. name)
  else
    failures = failures + 1
    io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n")
  end
end

local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR))
local root = base .. "/ui files"
vim.fn.mkdir(root .. "/src", "p")
vim.api.nvim_cmd({ cmd = "cd", args = { root } }, {})
local function open(name)
  local buf = vim.api.nvim_create_buf(true, false)
  if name then vim.api.nvim_buf_set_name(buf, root .. "/" .. name) end
  vim.api.nvim_set_current_buf(buf)
  return buf, vim.api.nvim_get_current_win()
end
local function rendered(win)
  return vim.api.nvim_eval_statusline(vim.o.statusline, {
    winid = win or vim.api.nvim_get_current_win(),
    maxwidth = vim.api.nvim_win_get_width(win or 0),
    highlights = true,
  })
end

test("statusline is installed for normal startup", function()
  local ok, statusline = pcall(require, "config.statusline")
  assert(ok, "statusline module is missing")
  statusline.setup()
  local buf = open("src/reader.lua")
  vim.bo[buf].filetype = "lua"
  local text = rendered().str
  assert(text:find("src/reader.lua", 1, true), text)
  assert(text:find("lua", 1, true) and text:find("1:1", 1, true), text)
end)

test("untrusted filename and Git branch stay literal and never execute statusline code", function()
  vim.g.reader_statusline_injected = 0
  local buf = open("src/odd%{execute('let g:reader_statusline_injected=1')}\tline\n日本語.lua")
  vim.b[buf].reader_git = { branch = "topic%{execute('let g:reader_statusline_injected=2')}\nname", added = 2, changed = 1, removed = 3 }
  vim.o.columns = 240
  local text = rendered().str
  assert(text:find("odd%{execute", 1, true) and text:find("\\tline\\n日本語.lua", 1, true), text)
  assert(text:find("topic%{execute", 1, true) and text:find("+2 ~1 -3", 1, true), text)
  assert(not text:find("[\r\n\t\27]"), "control characters escaped the label")
  assert(vim.g.reader_statusline_injected == 0, "filename or branch evaluated as code")
  vim.o.columns = 100
end)

test("modified and readonly flags follow buffer state and disappear after saving state", function()
  local buf = open("reader.txt")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
  vim.bo[buf].readonly = true
  assert(rendered().str:find("[+]", 1, true) and rendered().str:find("[RO]", 1, true))
  vim.bo[buf].modified, vim.bo[buf].readonly = false, false
  assert(not rendered().str:find("[+]", 1, true) and not rendered().str:find("[RO]", 1, true))
end)

test("inactive fixed-buffer windows show their own filename and cursor without switching buffers", function()
  local first, win = open("first.lua")
  vim.api.nvim_buf_set_lines(first, 0, -1, false, { "first", "second", "third" })
  vim.api.nvim_win_set_cursor(win, { 2, 2 })
  vim.wo[win].winfixbuf = true
  vim.cmd.vsplit()
  vim.wo.winfixbuf = false
  local second = open("second.lua")
  local text = rendered(win).str
  assert(text:find("first.lua", 1, true) and text:find("2:3", 1, true), text)
  assert(not text:find("second.lua", 1, true) and not text:find("NORMAL", 1, true), text)
  assert(vim.api.nvim_get_current_buf() == second and vim.api.nvim_win_get_buf(win) == first)
  vim.cmd.close()
  vim.wo.winfixbuf = false
end)

test("narrow windows keep filename and unsaved state while dropping optional Git and type", function()
  vim.o.columns = 100
  local buf, win = open("src/a/long/path/reader.lua")
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "dirty" })
  vim.b[buf].reader_git = { branch = "long-topic-branch", added = 3, changed = 2, removed = 1 }
  vim.cmd.vsplit()
  vim.api.nvim_win_set_width(win, 28)
  local text = rendered(win).str
  assert(text:find("reader.lua", 1, true) and text:find("[+]", 1, true), text)
  assert(not text:find("long-topic-branch", 1, true) and not text:find("+3", 1, true), text)
  assert(vim.fn.strdisplaywidth(text) <= 28, text)
  vim.cmd.close()
end)

test("repository paths survive a nested working directory without filesystem or Git calls in render", function()
  vim.fn.mkdir(root .. "/worktree/src", "p")
  vim.fn.writefile({ "gitdir: ../metadata" }, root .. "/worktree/.git")
  vim.api.nvim_cmd({ cmd = "cd", args = { root .. "/worktree/src" } }, {})
  open("worktree/src/entry.lua")
  local system, stat = vim.system, vim.uv.fs_stat
  local calls = 0
  vim.system = function(...) calls = calls + 1; return system(...) end
  vim.uv.fs_stat = function(...) calls = calls + 1; return stat(...) end
  local ok, result = pcall(rendered)
  vim.system, vim.uv.fs_stat = system, stat
  vim.api.nvim_cmd({ cmd = "cd", args = { root } }, {})
  assert(ok and calls == 0)
  assert(result.str:find("src/entry.lua", 1, true) and not result.str:find("worktree/", 1, true), result.str)
  vim.api.nvim_buf_set_name(0, root .. "/moved.lua")
  assert(rendered().str:find("moved.lua", 1, true) and not rendered().str:find("entry.lua", 1, true))
end)

test("progress, exceptional encodings and line endings, and large file sizes follow buffer text", function()
  local buf = open("format.txt")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four" })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.bo.fileencoding, vim.bo.fileformat = "euc-jp", "dos"
  local text = rendered().str
  assert(text:find("50%", 1, true) and text:find("euc-jp", 1, true) and text:find("CRLF", 1, true), text)
  vim.bo.fileencoding, vim.bo.fileformat = "utf-8", "unix"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { string.rep("x", 1024 * 1024 + 1) })
  text = rendered().str
  assert(text:find("MiB", 1, true) and not text:find("utf-8", 1, true) and not text:find("LF", 1, true), text)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "short" })
  assert(not rendered().str:find("MiB", 1, true))
end)

test("recording and read-only state have distinct highlights", function()
  open("record.txt")
  vim.bo.readonly = true
  vim.cmd.normal({ args = { "qa" }, bang = true })
  local recording = rendered()
  vim.cmd.normal({ args = { "q" }, bang = true })
  assert(recording.str:find("REC @a", 1, true) and not rendered().str:find("REC", 1, true), recording.str)
  local seen = {}
  for _, hl in ipairs(recording.highlights) do seen[hl.group] = true end
  assert(seen.ReaderStatusRecording and seen.ReaderStatusReadonly)
end)

test("unnamed and special buffers use readable labels", function()
  open()
  assert(rendered().str:find("[No Name]", 1, true))
  for _, fixture in ipairs({ { "explorer", "Explorer" }, { "terminal", "Terminal" }, { "quickfix", "Quickfix" } }) do
    open()
    if fixture[1] == "explorer" then vim.bo.filetype = "explorer"
    elseif fixture[1] == "terminal" then vim.api.nvim_open_term(0, {})
    else vim.bo.buftype = "quickfix" end
    assert(rendered().str:find(fixture[2], 1, true), rendered().str)
  end
end)

test("dark and light backgrounds refresh readable distinct active and inactive highlights", function()
  open("colors.lua")
  local dark
  for _, background in ipairs({ "dark", "light" }) do
    vim.o.background = background
    vim.cmd.colorscheme("catppuccin")
    local active = vim.api.nvim_get_hl(0, { name = "ReaderStatus", link = false })
    local inactive = vim.api.nvim_get_hl(0, { name = "ReaderStatusInactive", link = false })
    assert(active.fg and active.bg and active.fg ~= active.bg, "active text has no contrast")
    assert(inactive.fg and inactive.bg and inactive.fg ~= inactive.bg, "inactive text has no contrast")
    assert(active.bg ~= inactive.bg, "active window is indistinguishable")
    if dark then assert(active.fg ~= dark.fg and active.bg ~= dark.bg, "palette did not follow background") end
    dark = active
    assert(rendered().str:find("colors.lua", 1, true))
  end
  vim.o.background = "dark"
end)

-- A real attached UI is required: ui2 intentionally does nothing in headless mode.
test("attached normal startup supports command editing, search, messages, confirmation and UI toggle", function()
  assert(pcall(require, "config.ui"), "UI module is missing")
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE", "-c",
    "lua require('config.statusline').setup(); require('config.ui').setup()" }, { rpc = true })
  assert(child > 0, "could not start attached Neovim")
  local pid = vim.fn.jobpid(child)
  local timeout = vim.defer_fn(function() pcall(vim.uv.kill, pid, 9) end, 15000)
  local function lua(code, ...)
    if vim.rpcrequest(child, "nvim_get_mode").blocking then return nil end
    return vim.rpcrequest(child, "nvim_exec_lua", code, { ... })
  end
  local function input(keys) vim.rpcrequest(child, "nvim_input", keys) end
  local function wait_for(code, message)
    assert(vim.wait(3000, function() return lua(code) == true end, 10), message)
  end
  local ok, err = pcall(function()
    vim.rpcrequest(child, "nvim_ui_attach", 100, 30, { rgb = true })
    wait_for("return vim.v.vim_did_enter == 1 and vim.fn.exists(':UIToggle') == 2", "UI startup failed")
    lua("vim.api.nvim_buf_set_lines(0,0,-1,false,{'alpha 日本語', 'beta needle', 'gamma needle'}); vim.bo.modified=false")
    wait_for("local u=require('vim._core.ui2'); return vim.api.nvim_win_is_valid(u.wins.cmd)", "ui2 did not attach")
    input(":UITog<Tab>")
    wait_for("return vim.fn.getcmdline() == 'UIToggle'", "command completion failed")
    input("<Esc>")
    input(":echo '日本語'")
    wait_for("return vim.fn.getcmdline() == \"echo '日本語'\"", "colon Unicode input was lost")
    input("<Left><Left>X<BS><End><CR>")
    wait_for("local u=require('vim._core.ui2'); return table.concat(vim.api.nvim_buf_get_lines(u.bufs.cmd,0,-1,false),' '):find('日本語',1,true) ~= nil", "message not visible")
    input("/needle<CR>")
    wait_for("return vim.api.nvim_win_get_cursor(0)[1] == 2", "forward search failed")
    input("?alpha<CR>")
    wait_for("return vim.api.nvim_win_get_cursor(0)[1] == 1", "backward search failed")
    input(":echoerr 'reader UI error'<CR>")
    wait_for("return vim.v.errmsg:find('reader UI error',1,true) ~= nil", "error lost")
    input(":messages<CR>")
    wait_for("local u=require('vim._core.ui2'); return vim.api.nvim_win_is_valid(u.wins.pager) and not vim.api.nvim_win_get_config(u.wins.pager).hide", "message pager not visible")
    input("<CR>")
    wait_for("return vim.bo.filetype == 'pager'", "could not enter pager")
    input("q")
    wait_for("local u=require('vim._core.ui2'); return not vim.api.nvim_win_is_valid(u.wins.pager) or vim.api.nvim_win_get_config(u.wins.pager).hide", "pager did not close")
    input(":lua vim.g.reader_confirm=vim.fn.confirm('Continue reader test?', '&Yes\\n&No', 2)<CR>")
    wait_for("local u=require('vim._core.ui2'); return vim.api.nvim_win_is_valid(u.wins.dialog) and not vim.api.nvim_win_get_config(u.wins.dialog).hide", "confirmation dialog not visible")
    input("n")
    wait_for("return vim.g.reader_confirm ~= nil", "confirmation response lost")
    assert(lua("return vim.g.reader_confirm") == 2, "confirmation chose wrong response: " .. vim.inspect(lua("return vim.g.reader_confirm")))
    input(":UIToggle<CR>")
    wait_for("local u=require('vim._core.ui2'); return not vim.api.nvim_win_is_valid(u.wins.cmd)", "toggle did not disable UI")
    input(":let g:reader_legacy_input = 1<CR>")
    wait_for("return vim.g.reader_legacy_input == 1", "legacy command input broken")
    input(":UIToggle<CR>")
    input(":echo 'UI enabled'<CR>")
    wait_for("local u=require('vim._core.ui2'); return vim.api.nvim_win_is_valid(u.wins.cmd)", "toggle did not reenable UI")
    assert(lua("return vim.api.nvim_buf_get_lines(0,0,-1,false)[1]") == "alpha 日本語", "UI changed source text")
    local history = lua("return vim.api.nvim_exec2('messages',{output=true}).output")
    assert(not history:find("stack traceback", 1, true) and not history:find("Error executing", 1, true), history)
  end)
  if not ok then
    io.stderr:write("attached failure state: " .. vim.inspect(lua("return {errmsg=vim.v.errmsg, mode=vim.api.nvim_get_mode(), ui=require('vim._core.ui2').cfg, wins=require('vim._core.ui2').wins, history=vim.api.nvim_exec2('messages',{output=true}).output}")) .. "\n")
  end
  timeout:stop()
  timeout:close()
  pcall(vim.rpcnotify, child, "nvim_command", "qa!")
  if vim.fn.jobwait({ child }, 1000)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
  if not ok then error(err) end
end)

if failures > 0 then vim.cmd("cquit 1") end
print(tostring(passed) .. " UI tests passed")
vim.cmd("qa!")
