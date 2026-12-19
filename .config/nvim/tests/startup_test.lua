local passed, failures = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end

local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/startup fixtures"
vim.fn.mkdir(base .. "/directory with spaces", "p")
vim.fn.mkdir(base .. "/empty cwd", "p")
local root = base .. "/directory with spaces"
vim.fn.writefile({ "visible needle" }, root .. "/visible.txt")
vim.fn.writefile({ "ignored needle" }, root .. "/ignored.txt")
vim.fn.writefile({ "ignored.txt" }, root .. "/.gitignore")
vim.fn.mkdir(root .. "/.git", "p")
vim.fn.writefile({ "ref: refs/heads/main" }, root .. "/.git/HEAD")
vim.fn.writefile({ "[core]", "repositoryformatversion = 0" }, root .. "/.git/config")
vim.fn.writefile({ "", "# Heading", "", "body" }, root .. "/readme.md")

local function child(settings, file, fn)
  local args = { vim.v.progpath, "--embed", "-n", "-i", "NONE" }
  if settings then
    vim.list_extend(args, { "--cmd", 'lua package.preload["config.settings"]=function() return ' .. settings .. ' end' })
  end
  if file then args[#args + 1] = file end
  local channel = vim.fn.jobstart(args, { rpc = true, cwd = base .. "/empty cwd" })
  assert(channel > 0, "child did not start")
  local pid = vim.fn.jobpid(channel)
  local function lua(code, ...) return vim.rpcrequest(channel, "nvim_exec_lua", code, { ... }) end
  local ok, err = pcall(function()
    vim.rpcrequest(channel, "nvim_ui_attach", 120, 40, { rgb = true })
    assert(vim.wait(3000, function() return lua("return vim.v.vim_did_enter == 1") end, 10), "startup timed out")
    fn(lua, channel)
    local messages = lua("return vim.api.nvim_exec2('messages',{output=true}).output")
    assert(not messages:find("Error executing", 1, true) and not messages:find("stack traceback", 1, true), messages)
  end)
  if not ok then
    local captured, output = pcall(lua, [[return vim.inspect({
      messages=vim.api.nvim_exec2('messages',{output=true}).output,
      lines=vim.api.nvim_buf_get_lines(0,0,-1,false)})]])
    if captured then err = tostring(err) .. "\nChild state: " .. output end
  end
  pcall(vim.rpcnotify, channel, "nvim_command", "qa!")
  if vim.fn.jobwait({channel}, 1500)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
  assert(ok, err)
end

local function unloaded(lua, names)
  for _, name in ipairs(names or { "search", "explorer", "markdown" }) do
    assert(lua("return package.loaded['config.' .. ...] == nil", name), name .. " loaded before use")
  end
end

local function wait(lua, code, message)
  assert(vim.wait(4000, function() return lua(code) == true end, 10), message or code)
end

local markdown_marks = [[local ns=vim.api.nvim_get_namespaces()['reader-markdown:'..vim.api.nvim_get_current_win()]
  return ns and #vim.api.nvim_buf_get_extmarks(0,ns,0,-1,{})>0 or false]]

test("startup keeps optional features unloaded and their commands discoverable", function()
  child(nil, nil, function(lua)
    unloaded(lua)
    for _, command in ipairs({ "SearchFiles", "SearchGrep", "SearchLiteral", "Explorer", "ExplorerReveal", "ExplorerRestore",
      "ExplorerIconsToggle", "ExplorerGitToggle", "MarkdownToggle" }) do
      assert(lua("return vim.fn.exists(':' .. ...) == 2", command), command .. " is missing")
    end
    assert(lua([[local c=vim.api.nvim_get_commands({}); return c.SearchFiles.bang and c.SearchGrep.bang
      and c.SearchFiles.nargs=='?' and c.SearchFiles.complete=='dir' and c.Explorer.complete=='dir']]))
    vim.wait(600, function() return false end, 20)
    unloaded(lua)
  end)
end)

test("opening ordinary text does not initialize optional features", function()
  child(nil, root .. "/visible.txt", function(lua) unloaded(lua) end)
end)

test("ReaderInfo and health preserve configured states without loading optional features", function()
  child([[{explorer={icons=false,show_hidden=false,width=28,git={enabled=false}},
    markdown={enabled=false},git={enabled=false},blame={enabled=false}}]], nil, function(lua)
    unloaded(lua)
    local snapshot = lua("return require('config.info').snapshot()")
    assert(snapshot.explorer.icons == false and snapshot.explorer.width == 28 and snapshot.explorer.git.enabled == false)
    assert(snapshot.markdown.enabled == false and snapshot.markdown.options.enabled == false)
    lua("vim.cmd.ReaderInfo(); require('config.health').inspect()")
    assert(lua([[return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n'):find('ASCII',1,true) ~= nil]]))
    unloaded(lua)
  end)
end)

test("ReaderInfo reports enabled defaults before first feature use", function()
  child(nil, nil, function(lua)
    unloaded(lua)
    local snapshot = lua("return require('config.info').snapshot()")
    assert(snapshot.explorer.icons == true and snapshot.explorer.git.enabled == true)
    assert(snapshot.markdown.enabled == true and snapshot.markdown.options.enabled == true)
    unloaded(lua)
  end)
end)

test("first Explorer command accepts spaces and applies initial settings only once", function()
  child([[{explorer={icons=false,show_hidden=false,width=28,git={enabled=false}}}]], nil, function(lua)
    unloaded(lua)
    lua("vim.api.nvim_cmd({cmd='Explorer',args={...}}, {})", root)
    assert(lua("return vim.bo.filetype=='explorer' and vim.api.nvim_win_get_width(0)==28"))
    local status = lua("return require('config.explorer').status()")
    assert(status.root == root and status.icons == false and status.show_hidden == false)
    assert(status.git.enabled == false and status.open)
    local handlers = lua("return #vim.api.nvim_get_autocmds({group='SelfExplorer'})")
    lua("vim.cmd.ExplorerIconsToggle(); vim.cmd.Explorer(); vim.cmd.Explorer()")
    assert(lua("return require('config.explorer').status().icons == true"), "opening again reset the icon toggle")
    assert(lua("return #vim.api.nvim_get_autocmds({group='SelfExplorer'})") == handlers, "duplicate Explorer handlers")
    unloaded(lua, { "search", "markdown" })
  end)
end)

test("first Explorer toggle commands persist when the tree is subsequently opened", function()
  child(nil, nil, function(lua)
    unloaded(lua)
    lua("vim.cmd.ExplorerIconsToggle(); vim.cmd.ExplorerGitToggle(); vim.cmd.Explorer()")
    local status = lua("return require('config.explorer').status()")
    assert(status.open and status.icons == false and status.git.enabled == false)
    lua("vim.cmd.Explorer(); vim.cmd.ExplorerRestore()")
  end)
end)

test("direct Explorer API initializes the configured settings on first open", function()
  child([[{explorer={icons=false,width=27,git={enabled=false}}}]], nil, function(lua)
    unloaded(lua)
    lua("require('config.explorer').open({cwd=...})", root)
    assert(lua("return vim.bo.filetype=='explorer' and vim.api.nvim_win_get_width(0)==27"))
    assert(lua("return require('config.explorer').status().icons == false"))
    assert(lua("return #vim.api.nvim_get_autocmds({group='SelfExplorer'}) > 0"))
  end)
end)

test("first reveal key opens the current file in Explorer", function()
  child(nil, root .. "/visible.txt", function(lua, channel)
    unloaded(lua)
    vim.rpcrequest(channel, "nvim_input", " E")
    wait(lua, "return vim.bo.filetype=='explorer'", "reveal key did not open Explorer")
    wait(lua, "return vim.api.nvim_get_current_line():find('visible.txt',1,true)~=nil", "current file was not revealed")
  end)
end)

test("first Explorer rename preserves edits made before opening the tree", function()
  local src, dst = root .. "/before.txt", root .. "/after.txt"
  vim.fn.writefile({ "on disk" }, src)
  child(nil, src, function(lua, channel)
    local buf = lua([[vim.api.nvim_buf_set_lines(0,0,-1,false,{"unsaved"})
      return vim.api.nvim_get_current_buf()]])
    unloaded(lua)
    lua([[vim.ui.input=function(_, respond) respond("after.txt") end
      vim.cmd.ExplorerReveal()]])
    wait(lua, "return vim.bo.filetype=='explorer' and vim.api.nvim_get_current_line():find('before.txt',1,true)~=nil")
    vim.rpcrequest(channel, "nvim_input", "r")
    assert(vim.wait(2000, function() return lua("return vim.api.nvim_buf_get_name(...)", buf) == dst end, 10),
      "the buffer opened at startup could not be renamed")
    assert(not vim.uv.fs_stat(src) and vim.fn.readfile(dst)[1] == "on disk")
    assert(lua([[local b=...; return vim.bo[b].modified and vim.api.nvim_buf_get_lines(b,0,1,false)[1]=="unsaved"]], buf))
    lua("vim.api.nvim_buf_call(..., function() vim.cmd.write() end)", buf)
    assert(vim.fn.readfile(dst)[1] == "unsaved")
  end)
end)

test("changes on disk before the first Explorer command still block a move", function()
  local src, dst = root .. "/external.txt", root .. "/unexpected.txt"
  vim.fn.writefile({ "initial" }, src)
  child(nil, src, function(lua)
    unloaded(lua)
    vim.fn.writefile({ "external edit" }, src)
    lua("vim.cmd.ExplorerReveal()")
    local result = lua([[local moved,err=require("config.explorer.operations").move(...)
      return { moved=moved, err=err }]], src, dst)
    assert(not result.moved and result.err:find("File changed", 1, true), vim.inspect(result))
    assert(vim.fn.readfile(src)[1] == "external edit" and not vim.uv.fs_stat(dst))
  end)
end)

test("first SearchFiles preserves bang and the directory argument", function()
  child(nil, nil, function(lua)
    unloaded(lua)
    lua("vim.api.nvim_cmd({cmd='SearchFiles',bang=true,args={...}}, {})", root)
    wait(lua, "return vim.bo.buftype=='terminal'", "file picker did not open")
    wait(lua, [[return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n'):find('ignored.txt',1,true)~=nil]],
      "bang or directory argument was lost")
    lua("require('config.search').close()")
    unloaded(lua, { "explorer", "markdown" })
  end)
end)

test("first SearchGrep preserves bang and the directory argument", function()
  child(nil, nil, function(lua, channel)
    unloaded(lua)
    lua("vim.api.nvim_cmd({cmd='SearchGrep',bang=true,args={...}}, {})", root)
    wait(lua, "return vim.bo.buftype=='terminal'", "text picker did not open")
    wait(lua, [[return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n'):find('Search>',1,true)~=nil]])
    vim.rpcrequest(channel, "nvim_input", "ignored needle")
    wait(lua, [[return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n'):find('ignored.txt',1,true)~=nil]],
      "bang or directory argument was lost")
    lua("require('config.search').close()")
    unloaded(lua, { "explorer", "markdown" })
  end)
end)

test("opening Markdown at startup decorates the first buffer", function()
  child(nil, root .. "/readme.md", function(lua)
    wait(lua, markdown_marks, "initial Markdown buffer was not decorated")
    unloaded(lua, { "search", "explorer" })
  end)
end)

test("entering Markdown later initializes decoration with current colors", function()
  child([[{colors={light={red='#123456'}}}]], root .. "/visible.txt", function(lua)
    unloaded(lua)
    lua("vim.o.background='light'; vim.cmd.colorscheme('catppuccin'); vim.api.nvim_cmd({cmd='edit',args={...}}, {})", root .. "/readme.md")
    wait(lua, markdown_marks, "later Markdown buffer was not decorated")
    assert(lua("return vim.api.nvim_get_hl(0,{name='ReaderMarkdownH1',link=false}).fg") == 0x123456)
    local handlers = lua("return #vim.api.nvim_get_autocmds({group='ReaderMarkdown'})")
    lua("vim.cmd.MarkdownToggle(); vim.cmd.MarkdownToggle()")
    assert(lua("return #vim.api.nvim_get_autocmds({group='ReaderMarkdown'})") == handlers)
  end)
end)

test("disabled Markdown remains unloaded until its first toggle", function()
  child([[{markdown={enabled=false}}]], root .. "/readme.md", function(lua)
    unloaded(lua)
    lua("vim.cmd.MarkdownToggle()")
    wait(lua, markdown_marks, "disabled Markdown could not be enabled with its first command")
    assert(lua("return require('config.markdown').status().enabled == false"), "buffer toggle changed the default")
  end)
end)

print(("%d startup tests passed"):format(passed))
if failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
