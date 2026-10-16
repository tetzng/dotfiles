-- Exercise actual attached UI input; no Explorer handlers or vim.ui prompts are replaced.
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR))
local root = base .. "/mouse reader fixtures"
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
end
write(root .. "/00 folder/inside.txt", "inside fixture\n")
write(root .. "/alpha.lua", "local alpha = 1\n")
write(root .. "/beta.lua", "local beta = 2\n")
write(root .. "/main.txt", "preserve editor contents\n")
for i = 1, 100 do write(string.format("%s/row-%03d.txt", root, i), "row fixture\n") end

local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE" }, { rpc = true })
assert(child > 0, "could not start attached Neovim")
local pid = vim.fn.jobpid(child)
local function request(method, ...) return vim.rpcrequest(child, method, ...) end
local function lua(code, ...)
  if request("nvim_get_mode").blocking then return nil end
  return request("nvim_exec_lua", code, { ... })
end
local function input(keys) request("nvim_input", keys) end
local function wait_for(code, message)
  assert(vim.wait(4000, function() return lua(code) == true end, 10), message or code)
end
local function rows(win)
  return lua("return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(...),0,-1,false)", win)
end
local function row(win, text)
  for i, line in ipairs(rows(win)) do if line:find(text, 1, true) then return i end end
  error("Explorer entry missing: " .. text)
end
local function mouse(button, action, win, line, modifiers)
  local position = lua("local win,line=...; local p=vim.fn.screenpos(win,line,1); return {p.row-1,p.col-1}", win, line)
  assert(position and position[1] >= 0 and position[2] >= 0, "mouse target is outside viewport")
  request("nvim_input_mouse", button, action, modifiers or "", 0, position[1], position[2])
  -- Each mouse event must reach the main loop before the next position is sent.
  vim.wait(20, function() return false end, 5)
end
local function click(win, line, twice)
  -- Independent user clicks must exceed mousetime. A physical double-click
  -- includes the first press that focuses an inactive window.
  vim.wait(lua("return vim.o.mousetime") + 20, function() return false end, 10)
  mouse("left", "press", win, line)
  mouse("left", "release", win, line)
  if twice then
    mouse("left", "press", win, line, "2")
    mouse("left", "release", win, line)
  end
end
local function start()
  input("<Esc>")
  lua("for _,w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do if vim.bo[vim.api.nvim_win_get_buf(w)].filetype=='explorer' then vim.api.nvim_win_close(w,true) end end")
  lua("vim.cmd.only();vim.api.nvim_cmd({cmd='edit',args={...}},{});vim.g.mouse_editor=vim.api.nvim_get_current_win()", root .. "/main.txt")
  input(":Explorer " .. root .. "<CR>")
  wait_for("return vim.bo.filetype=='explorer' and #vim.api.nvim_buf_get_lines(0,0,-1,false)>100", "Explorer not ready")
  return lua("return vim.api.nvim_get_current_win()"), lua("return vim.g.mouse_editor")
end
local failures, passed = 0, 0
local function capture(name)
  local grid = lua([[local lines={} for r=1,vim.o.lines do local line={} for c=1,vim.o.columns do line[#line+1]=vim.fn.screenstring(r,c) end lines[#lines+1]=table.concat(line) end return lines]])
  if grid and grid ~= vim.NIL then
    vim.fn.writefile({ "=== " .. name .. " ===" }, base .. "/mouse-ui-grids.txt", "a")
    vim.fn.writefile(grid, base .. "/mouse-ui-grids.txt", "a")
  end
end
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else
    failures = failures + 1
    io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n")
    capture("Failure: " .. name)
  end
end

request("nvim_ui_attach", 110, 32, { rgb = true })
wait_for("local u=require('vim._core.ui2');return vim.v.vim_did_enter==1 and vim.api.nvim_win_is_valid(u.wins.cmd)", "ordinary init did not enable ui2")

test("clicking Explorer from the editor selects the exact file without opening it", function()
  local tree, editor = start()
  input("<C-w>l")
  wait_for("return vim.api.nvim_get_current_win()==vim.g.mouse_editor")
  local selected = row(tree, "beta.lua")
  click(tree, selected)
  assert(lua("return vim.api.nvim_get_current_win()") == tree, "click did not focus Explorer")
  assert(lua("return vim.api.nvim_win_get_cursor(...)[1]", tree) == selected, "wrong file selected")
  assert(lua("return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(...))", editor) == root .. "/main.txt", "single click opened a file")
  capture("Single click from editor")
end)

test("double clicking a file opens it in the editor and preserves the sidebar", function()
  local tree, editor = start()
  input("<C-w>l")
  wait_for("return vim.api.nvim_get_current_win()==vim.g.mouse_editor")
  click(tree, row(tree, "alpha.lua"), true)
  wait_for("return vim.api.nvim_buf_get_name(0):sub(-9)=='alpha.lua'", "double click did not open file")
  assert(lua("return vim.api.nvim_get_current_win()") == editor, "file opened outside editor")
  assert(lua("return vim.api.nvim_win_is_valid(...)", tree), "sidebar closed")
  capture("Double click file")
end)

test("double clicking a folder expands and collapses the clicked row", function()
  local tree = start()
  click(tree, row(tree, "00 folder/"), true)
  wait_for("return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),' '):find('inside.txt',1,true)~=nil", "folder did not expand")
  click(tree, row(tree, "00 folder/"), true)
  wait_for("return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),' '):find('inside.txt',1,true)==nil", "folder did not collapse")
end)

test("scrolling over an inactive Explorer moves its viewport and clicks use the visible row", function()
  local tree, editor = start()
  input("<C-w>l")
  wait_for("return vim.api.nvim_get_current_win()==vim.g.mouse_editor")
  local before = lua("return vim.fn.getwininfo(...)[1].topline", tree)
  for _ = 1, 4 do
    mouse("wheel", "down", tree, lua("return vim.fn.getwininfo(...)[1].topline", tree) + 8)
  end
  local after = lua("return vim.fn.getwininfo(...)[1].topline", tree)
  assert(after > before, "Explorer viewport did not scroll")
  local target = after + 5
  local expected = rows(tree)[target]
  click(tree, target)
  assert(lua("return vim.api.nvim_win_get_cursor(...)[1]", tree) == target, "scrolled click selected wrong row")
  assert(lua("return vim.api.nvim_get_current_line()") == expected, "scrolled click selected wrong item")
  assert(lua("return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(...),0,-1,false)[1]", editor) == "preserve editor contents")
  capture("Scrolled Explorer selection")
end)

test("clicking separate windows of the same tree preserves each window's selection", function()
  local first, editor = start()
  input("<C-w>v")
  wait_for("local n=0;for _,w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do if vim.bo[vim.api.nvim_win_get_buf(w)].filetype=='explorer' then n=n+1 end end;return n==2", "second tree window did not open")
  local second = lua("return vim.api.nvim_get_current_win()")
  assert(first ~= second)
  lua("vim.api.nvim_set_current_win(...)", editor)
  local first_row, second_row = row(first, "beta.lua"), row(second, "alpha.lua")
  click(first, first_row)
  click(second, second_row)
  assert(lua("return vim.api.nvim_get_current_win()") == second, "click focused wrong tree window")
  assert(lua("return vim.api.nvim_win_get_cursor(...)[1]", first) == first_row, "click changed other tree's selection")
  assert(lua("return vim.api.nvim_win_get_cursor(...)[1]", second) == second_row, "second tree selected wrong row")
  assert(lua("return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(...))", editor) == root .. "/main.txt")
  capture("Independent mouse selections in shared tree windows")
end)

test("create uses the real input prompt and keeps literal Japanese and percent filename", function()
  local tree = start()
  click(tree, row(tree, "alpha.lua"))
  input("a")
  wait_for("return vim.fn.getcmdtype()=='@'", "create prompt did not open")
  capture("Real create input prompt")
  input("created 日本語 %name.txt<CR>")
  assert(vim.wait(4000, function() return vim.fn.filereadable(root .. "/created 日本語 %name.txt") == 1 end, 10), "created file missing")
  assert(vim.fn.filereadable(root .. "/created 日本語 %name.txt") == 1, "create did not preserve literal filename")
  assert(vim.wait(4000, function()
    local content = rows(tree)
    for _, line in ipairs(content) do if line:find("created 日本語 %name.txt", 1, true) then return true end end
    return false
  end, 10), "created file did not appear in tree")
  capture("Created literal filename through input prompt")
end)

test("trash Cancel keeps the file and explicit confirmation removes only that fixture", function()
  local tree = start()
  click(tree, row(tree, "beta.lua"))
  input("d")
  wait_for("local u=require('vim._core.ui2');return vim.api.nvim_win_is_valid(u.wins.dialog) and not vim.api.nvim_win_get_config(u.wins.dialog).hide", "trash selection prompt missing")
  capture("Real trash selection prompt")
  input("1<CR>")
  wait_for("return vim.bo.filetype=='explorer' and vim.fn.getcmdtype()==''", "Cancel did not return to Explorer")
  assert(vim.fn.filereadable(root .. "/beta.lua") == 1, "Cancel removed the file")
  click(tree, row(tree, "beta.lua"))
  input("d")
  wait_for("local u=require('vim._core.ui2');return vim.api.nvim_win_is_valid(u.wins.dialog) and not vim.api.nvim_win_get_config(u.wins.dialog).hide", "second trash prompt missing")
  input("2<CR>")
  assert(vim.wait(4000, function() return vim.fn.filereadable(root .. "/beta.lua") == 0 end, 10), "confirmed trash did not remove fixture")
  assert(vim.fn.filereadable(root .. "/alpha.lua") == 1, "trash changed unrelated fixture")
  capture("Confirmed trash through real select prompt")
end)

pcall(vim.rpcnotify, child, "nvim_command", "qa!")
if vim.fn.jobwait({ child }, 1000)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
if failures > 0 then vim.cmd("cquit 1") end
print(tostring(passed) .. " attached mouse tests passed")
vim.cmd("qa!")
