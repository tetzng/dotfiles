local M = {}
local api = vim.api
local info_win, info_buf, source_win
local names = { "explorer", "git", "blame", "markdown", "ui", "statusline" }

local function initial_status(name)
  local options = require("config.preferences").initial(name)
  local result = vim.deepcopy(options)
  result.options, result.reason = options, "Waiting for first use"
  if name == "markdown" then
    local disabled = vim.b.reader_markdown_disabled
    result.buffer_enabled = disabled == nil and options.enabled or disabled == false
    result.rendered = false
  end
  return result
end

---@return table<string, table>
function M.snapshot()
  local result = {}
  for _, name in ipairs(names) do
    local module = package.loaded["config." .. name]
    result[name] = module and type(module.status) == "function" and module.status()
      or initial_status(name)
  end
  result.colors = require("config.theme").status()
  return result
end

local function on(value) return value and "on" or "off" end
local function display(value) return require("config.paths").display(tostring(value)) end

function M.show()
  local source = api.nvim_get_current_win()
  if source ~= info_win then source_win = source
  elseif source_win and api.nvim_win_is_valid(source_win) then source = source_win end
  local snapshot = api.nvim_win_call(source, M.snapshot)
  local lines = { "Reader settings", "", "File: " .. display(vim.fn.stdpath("config") .. "/lua/config/settings.lua"),
    "Edit the file and restart Neovim to change initial settings.",
    "Toggle commands affect this session only; MarkdownToggle affects the current buffer.", "", "Current state" }
  for _, item in ipairs({ { "Git signs", "git" }, { "Current-line blame", "blame" },
    { "Markdown default", "markdown" }, { "Bundled UI2", "ui" }, { "Statusline", "statusline" } }) do
    local value = snapshot[item[2]]
    local initial = value.options and value.options.enabled
    lines[#lines + 1] = ("  %-22s %-3s  (initial: %s)"):format(item[1], on(value.enabled), on(initial))
    if value.reason then lines[#lines + 1] = "    " .. display(value.reason) end
  end
  local explorer = snapshot.explorer
  lines[#lines + 1] = "  Markdown current buffer: " .. on(snapshot.markdown.buffer_enabled)
  lines[#lines + 1] = "  Explorer icons: " .. (explorer.icons and "Nerd Font" or "ASCII")
  lines[#lines + 1] = "  Explorer Git: " .. on(explorer.git and explorer.git.enabled)
  lines[#lines + 1] = "  Explorer follow: " .. on(explorer.follow.enabled)
  lines[#lines + 1] = "  Dim ignored entries: " .. on(explorer.git and explorer.git.show_ignored)
  lines[#lines + 1] = "  Hidden entries (new tree): " .. on(explorer.show_hidden)
  if explorer.open then
    lines[#lines + 1] = "  Current tree: " .. display(explorer.root)
    lines[#lines + 1] = "  Root pinned: " .. on(explorer.pinned)
    lines[#lines + 1] = "  Hidden entries (current tree): " .. on(explorer.hidden)
  end
  if explorer.reason then lines[#lines + 1] = "    " .. display(explorer.reason) end
  local error = require("config.preferences").error()
  if error then lines[#lines + 1] = ""; lines[#lines + 1] = "Settings error: " .. display(error) end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Last completed work in this session"
  for _, item in ipairs({ { "Git signs", "git" }, { "Line blame", "blame" },
    { "Explorer Git status", "explorer" }, { "Markdown parse and build", "markdown" } }) do
    local elapsed = snapshot[item[2]].last_ms
    lines[#lines + 1] = ("  %-25s %s"):format(item[1], elapsed and ("%.1f ms"):format(elapsed) or "—")
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Effective module options"
  for _, name in ipairs(names) do
    lines[#lines + 1] = name .. ":"
    for _, line in ipairs(vim.split(vim.inspect(snapshot[name].options or {}), "\n", { plain = true })) do
      lines[#lines + 1] = "  " .. line
    end
  end
  lines[#lines + 1] = "colors:"
  for _, line in ipairs(vim.split(vim.inspect(snapshot.colors), "\n", { plain = true })) do lines[#lines + 1] = "  " .. line end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Run :checkhealth config for dependencies. Press r to refresh, q or Esc to close."
  if not info_win or not api.nvim_win_is_valid(info_win) then
    info_buf = api.nvim_create_buf(false, true)
    vim.bo[info_buf].bufhidden = "wipe"
    vim.bo[info_buf].filetype = "reader-info"
    vim.bo[info_buf].swapfile = false
    info_win = api.nvim_open_win(info_buf, true, { split = "below", height = math.max(5, math.min(24, math.floor(vim.o.lines / 2))) })
    vim.wo[info_win].number, vim.wo[info_win].relativenumber = false, false
    vim.wo[info_win].signcolumn, vim.wo[info_win].wrap = "no", false
    local function close()
      if info_win and api.nvim_win_is_valid(info_win) then api.nvim_win_close(info_win, true) end
    end
    for _, key in ipairs({ "q", "<Esc>" }) do
      vim.keymap.set("n", key, close, { buffer = info_buf, silent = true, desc = "Close reader settings" })
    end
    vim.keymap.set("n", "r", M.show, { buffer = info_buf, silent = true, desc = "Refresh reader settings" })
  else api.nvim_set_current_win(info_win) end
  vim.bo[info_buf].modifiable = true
  api.nvim_buf_set_lines(info_buf, 0, -1, false, lines)
  vim.bo[info_buf].modifiable = false
  vim.bo[info_buf].modified = false
end

function M.setup()
  api.nvim_create_user_command("ReaderInfo", M.show, { desc = "Show reader settings and runtime states" })
end

return M
