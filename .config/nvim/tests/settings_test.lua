local passed, failures = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end
local available, preferences = pcall(require, "config.preferences")
test("public settings reject invalid values before applying configuration", function()
  assert(available, "settings validation is unavailable")
  for _, fixture in ipairs({
    { "explorer", { icons = "false" }, "explorer.icons" },
    { "explorer", { follow = { auto_expand = 1 } }, "explorer.follow.auto_expand" },
    { "explorer", { follow = { collapse = true } }, "explorer.follow.collapse" },
    { "explorer", { git = { enabeld = true } }, "explorer.git.enabeld" },
    { "explorer", { width = -1 }, "explorer.width" },
    { "explorer", { width = 25.5 }, "explorer.width" },
    { "git", { poll_interval_ms = 0 }, "git.poll_interval_ms" },
    { "blame", { delay_ms = math.huge }, "blame.delay_ms" },
    { "colors", { dark = { blue = "red" } }, "colors.dark.blue" },
    { "colors", { dark = { bleu = "#123456" } }, "colors.dark.bleu" },
  }) do
    local ok, err = pcall(preferences.resolve, fixture[1], fixture[2])
    assert(not ok and tostring(err):find(fixture[3], 1, true), "invalid option was accepted or unnamed: " .. fixture[3])
  end
  local ok, err = pcall(preferences.validate, { markdon = {} })
  assert(not ok and tostring(err):find("markdon", 1, true), "unknown top-level option was ignored")
end)
if not available then vim.cmd("cquit 1"); return end

test("partial settings retain explicit false and keep independent owned copies", function()
  local input = { icons = false, git = { enabled = false }, follow = { enabled = false } }
  local first = preferences.resolve("explorer", input)
  assert(first.icons == false and first.git.enabled == false)
  assert(first.show_hidden == true and first.width == 34 and first.git.poll_interval_ms == 3000)
  first.git.enabled, first.width = true, 88
  assert(input.git.enabled == false and input.width == nil, "caller options were mutated")
  local second = preferences.resolve("explorer", {})
  assert(not first.follow.enabled and first.follow.auto_expand)
  assert(vim.deep_equal(second.follow, {
    enabled = true, auto_expand = true, auto_collapse = false, highlight_current = true, change_root = true,
  }))
  assert(second.width == 34 and second.git.enabled == true, "defaults were mutated")
end)

test("shared color overrides reach all feature highlights in dark and light mode", function()
  require("config.explorer").setup()
  require("config.markdown").setup()
  local theme = require("config.theme")
  theme.setup({ dark = { blue = "#123456", red = "#654321", mauve = "#abcdef" },
    light = { blue = "#234567", red = "#765432", mauve = "#fedcba" } })
  for _, mode in ipairs({ "dark", "light" }) do
    vim.o.background = mode
    vim.cmd.colorscheme("catppuccin")
    local blue = vim.api.nvim_get_hl(0, { name = "ExplorerIconBlue", link = false }).fg
    local red = vim.api.nvim_get_hl(0, { name = "ReaderMarkdownH1", link = false }).fg
    local mode_bg = vim.api.nvim_get_hl(0, { name = "ReaderStatusMode", link = false }).bg
    assert(blue == (mode == "dark" and 0x123456 or 0x234567), "Explorer ignored palette")
    assert(red == (mode == "dark" and 0x654321 or 0x765432), "Markdown ignored palette")
    assert(mode_bg == (mode == "dark" and 0xabcdef or 0xfedcba), "statusline ignored palette")
  end
  theme.setup({}); vim.o.background = "dark"; vim.cmd.colorscheme("catppuccin")
end)

local function child_with_settings(source, fn)
  local path = vim.fn.stdpath("config") .. "/lua/config/settings.lua"
  local previous = vim.fn.readfile(path)
  vim.fn.writefile(vim.split(source, "\n", { plain = true }), path)
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE" }, { rpc = true })
  assert(child > 0, "child did not start")
  local function lua(code, ...) return vim.rpcrequest(child, "nvim_exec_lua", code, { ... }) end
  local ok, err = pcall(function()
    vim.rpcrequest(child, "nvim_ui_attach", 110, 36, { rgb = true })
    assert(vim.wait(3000, function() return lua("return vim.v.vim_did_enter == 1") end, 10), "child startup timeout")
    fn(lua, child)
  end)
  vim.fn.writefile(previous, path)
  pcall(vim.fn.jobstop, child)
  assert(ok, err)
end

test("settings file controls disabled startup and toggles remain usable", function()
  child_with_settings([[return {
    explorer = { icons = false, show_hidden = false, width = 28, git = { enabled = false } },
    git = { enabled = false }, blame = { enabled = false }, markdown = { enabled = false },
    ui = { enabled = false }, statusline = { enabled = false },
  }]], function(lua)
    for _, name in ipairs({ "git", "blame", "markdown", "ui", "statusline" }) do
      assert(lua("return require('config.' .. ...).status().enabled", name) == false, name .. " ignored false")
    end
    assert(lua("return not vim.o.statusline:find('config.statusline', 1, true)"), "disabled statusline installed")
    lua("vim.cmd.UIToggle(); vim.cmd.StatuslineToggle(); vim.cmd.GitToggle()")
    assert(lua("return require('config.ui').status().enabled and require('config.git').status().enabled"))
    assert(lua("return vim.o.statusline:find('config.statusline', 1, true) ~= nil"))
    assert(lua("return require('config.settings').ui.enabled == false"), "toggle changed persistent options")
    local root = vim.env.NVIM_CONFIG_TEST_DIR .. "/settings-explorer"
    vim.fn.mkdir(root, "p"); vim.fn.writefile({ "hello" }, root .. "/visible.lua")
    vim.fn.writefile({ "secret" }, root .. "/.hidden")
    lua("require('config.explorer').open({cwd=...})", root)
    local listing
    assert(vim.wait(2000, function()
      listing = table.concat(lua("return vim.api.nvim_buf_get_lines(0,0,-1,false)"), "\n")
      return listing:find("visible.lua", 1, true) ~= nil
    end, 10), "timed out waiting for visible.lua")
    assert(listing:find("f visible.lua", 1, true), "ASCII icons not configured")
    assert(not listing:find(".hidden", 1, true), "hidden initial state ignored")
    assert(lua("return vim.api.nvim_win_get_width(0)") == 28, "configured sidebar width ignored")
    assert(lua("return require('config.explorer').status().git.enabled") == false)
  end)
end)

test("Markdown buffer toggle overrides a disabled default without changing other buffers", function()
  child_with_settings("return { markdown = { enabled = false }, blame = { enabled = false } }", function(lua)
    lua([[vim.api.nvim_buf_set_lines(0,0,-1,false,{'', '# Heading', '', 'body'}); vim.bo.filetype='markdown']])
    local function count()
      return lua([[local ns=vim.api.nvim_get_namespaces()['reader-markdown:'..vim.api.nvim_get_current_win()]
        return ns and #vim.api.nvim_buf_get_extmarks(0,ns,0,-1,{}) or 0]])
    end
    assert(count() == 0, "disabled Markdown was decorated")
    lua("vim.cmd.MarkdownToggle()")
    assert(vim.wait(2000, function() return count() > 0 end, 10), "buffer toggle did not override disabled default")
    lua([[vim.cmd.enew({bang=true}); vim.api.nvim_buf_set_lines(0,0,-1,false,{'', '# Another', '', 'body'}); vim.bo.filetype='markdown']])
    assert(count() == 0, "local toggle changed other buffers")
  end)
end)

test("statusline toggles from Explorer update every editor and preserve local labels", function()
  child_with_settings("return { blame = { enabled = false }, git = { enabled = false } }", function(lua)
    lua([[vim.cmd.vsplit(); vim.cmd.vsplit()
      require('config.explorer').open({cwd=vim.env.NVIM_CONFIG_TEST_DIR})]])
    assert(lua("return vim.bo.filetype == 'explorer' and vim.wo.statusline == ' Explorer '"))
    assert(lua("return require('config.statusline').status().installed"), "global status was inferred from Explorer's local label")
    lua("vim.cmd.StatuslineToggle()")
    assert(lua([[if require('config.statusline').status().enabled then return false end
      if vim.go.statusline:find('config.statusline',1,true) then return false end
      for _,win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_call(win,function() return vim.o.statusline:find('config.statusline',1,true) end) then return false end
      end
      return vim.wo.statusline == ' Explorer ']]), "reader statusline survived disabling from Explorer")
    lua("vim.cmd.StatuslineToggle()")
    assert(lua([[if vim.wo.statusline ~= ' Explorer ' then return false end
      for _,win in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype ~= 'explorer'
          and not vim.api.nvim_win_call(win,function() return vim.o.statusline:find('config.statusline',1,true) end) then return false end
      end
      return require('config.statusline').status().installed]]), "re-enabling overwrote a local label or missed an editor")
  end)
end)

test("statusline disabling removes owned local copies and preserves customized options", function()
  child_with_settings("return { blame = { enabled = false }, git = { enabled = false } }", function(lua)
    lua([[local expression=vim.go.statusline; vim.wo.statusline=expression; vim.cmd.vsplit()
      vim.wo.statusline=' Custom status '; vim.o.laststatus=3; vim.o.showmode=true
      vim.cmd.StatuslineToggle()]])
    assert(lua([[if vim.go.statusline:find('config.statusline',1,true) then return false end
      for _,win in ipairs(vim.api.nvim_list_wins()) do
        if vim.wo[win].statusline:find('config.statusline',1,true) then return false end
      end
      return vim.wo.statusline==' Custom status ' and vim.o.laststatus==3 and vim.o.showmode]]),
      "owned copies remained or customized options were overwritten")
  end)
end)

test("repeated setup does not multiply event handlers or reset session toggles", function()
  for _, name in ipairs({ "explorer", "git", "blame", "markdown", "ui", "statusline" }) do
    local module = require("config." .. name)
    module.setup()
    local before = #vim.api.nvim_get_autocmds({})
    module.setup()
    assert(#vim.api.nvim_get_autocmds({}) == before, name .. " multiplied handlers")
  end
  vim.cmd.GitToggle()
  local enabled = require("config.git").status().enabled
  require("config.git").setup()
  assert(require("config.git").status().enabled == enabled, "no-argument setup reset toggle")
  vim.cmd.GitToggle()
end)

test("rejected setup leaves options and event registrations unchanged", function()
  for _, name in ipairs({ "explorer", "git", "blame", "markdown", "ui", "statusline" }) do
    local module = require("config." .. name)
    local before, handlers = module.status().options, #vim.api.nvim_get_autocmds({})
    local ok, err = pcall(module.setup, { unknown_option = false })
    assert(not ok and tostring(err):find(name .. ".unknown_option", 1, true), name .. " accepted an invalid setup")
    assert(vim.deep_equal(before, module.status().options), name .. " partially applied invalid options")
    assert(#vim.api.nvim_get_autocmds({}) == handlers, name .. " installed handlers on rejected setup")
    ok, err = pcall(module.setup, false)
    assert(not ok and tostring(err):find(name, 1, true), name .. " accepted false as an options table")
    assert(vim.deep_equal(before, module.status().options), name .. " changed options after a rejected scalar")
  end
end)

test("invalid settings report their exact key and fall back without breaking normal startup", function()
  child_with_settings("return { explorer = { git = { enabeld = false } } }", function(lua)
    assert(lua("return require('config.preferences').error():find('explorer.git.enabeld',1,true) ~= nil"))
    assert(lua("return vim.fn.exists(':Explorer') == 2 and vim.fn.exists(':ReaderInfo') == 2"))
  end)
end)

test("syntax errors in settings leave default reader commands usable", function()
  child_with_settings("return { explorer = ", function(lua)
    assert(lua("return require('config.preferences').error() ~= nil"), "settings syntax error was hidden")
    assert(lua("return vim.fn.exists(':Explorer') == 2 and vim.fn.exists(':GitToggle') == 2"))
  end)
end)

test("health reports missing CLI dependencies without trying to install them", function()
  child_with_settings("return { git={enabled=false}, blame={enabled=false}, explorer={git={enabled=false}} }", function(lua)
    local missing = vim.env.NVIM_CONFIG_TEST_DIR .. "/no-cli-here"
    vim.fn.mkdir(missing, "p")
    local records = lua([[local saved=vim.env.PATH; vim.env.PATH=...;
      local ok,value=pcall(require('config.health').inspect); vim.env.PATH=saved;
      assert(ok,value); return value]], missing)
    local levels = {}; for _, record in ipairs(records) do levels[record.name] = record.level end
    assert(levels.rg == "error" and levels.fzf == "error", "required search tools were not reported")
    assert(levels.bat == "info" and levels.git == "info", "optional or disabled features were reported as errors")
  end)
end)

test("ReaderInfo refresh follows the most recently inspected source window", function()
  child_with_settings("return { blame = { enabled = false }, git = { enabled = false } }", function(lua)
    local windows = lua([[vim.bo.filetype='markdown'; vim.b.reader_markdown_disabled=true
      local first=vim.api.nvim_get_current_win()
      vim.cmd.vsplit(); vim.cmd.enew(); vim.bo.filetype='markdown'; vim.b.reader_markdown_disabled=false
      return {first,vim.api.nvim_get_current_win()}]])
    local function shown(value)
      return lua([[local wanted=...; return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n')
        :find('Markdown current buffer: '..wanted,1,true) ~= nil]], value)
    end
    lua("vim.api.nvim_set_current_win(...); vim.cmd.ReaderInfo()", windows[1])
    assert(shown("off"), "first source's buffer override was ignored")
    lua("vim.api.nvim_set_current_win(...); vim.cmd.ReaderInfo()", windows[2])
    assert(shown("on"), "second source's buffer override was ignored")
    lua("vim.cmd.ReaderInfo()")
    assert(shown("on"), "refresh reverted to the first source window")
    lua("local map=vim.fn.maparg('r','n',false,true); assert(type(map.callback)=='function'); map.callback()")
    assert(shown("on"), "refresh key reverted to the first source window")
  end)
end)

test("ReaderInfo reports effective states and health covers enabled runtime dependencies", function()
  local snapshot = require("config.info").snapshot()
  assert(snapshot.git and snapshot.markdown and snapshot.explorer and snapshot.ui)
  assert(snapshot.explorer.follow.enabled and snapshot.explorer.follow.change_root)
  vim.cmd.ReaderInfo()
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(text:find("Git signs", 1, true) and text:find("Markdown", 1, true) and text:find("Explorer", 1, true), text)
  assert(text:find("Explorer follow: on", 1, true) and text:find("highlight_current", 1, true), text)
  assert(not vim.bo.modifiable and vim.bo.buftype == "nofile", "info is not a read-only view")
  vim.cmd.close()
  local records = require("config.health").inspect()
  local found = {}
  for _, record in ipairs(records) do found[record.name] = record end
  for _, name in ipairs({ "git", "rg", "fzf", "bat", "markdown", "markdown_inline", "ui2", "settings" }) do
    assert(found[name], "health omitted " .. name)
  end
end)

print(("Settings tests: %d passed, %d failed"):format(passed, failures))
vim.cmd(failures == 0 and "qa!" or "cquit 1")
