-- Keep the bundled UI's command, search, dialog and message history behavior.
local M = {}
local enabled = false
local available
local initialized, last_error = false, nil
---@type ReaderFeatureOptions
local options = { enabled = true }

local function apply(enable)
  if available == nil then
    local ok, ui = pcall(require, "vim._core.ui2")
    available = ok and type(ui.enable) == "function" and ui or false
  end
  if not available then
    enabled, last_error = false, "UI2 is unavailable in this Neovim runtime"
    if enable then vim.notify("UI2 is unavailable in this Neovim runtime", vim.log.levels.WARN) end
    return false
  end
  -- Preserve Enter to expand long output, which became opt-in in 0.13.
  if enable and vim.fn.has("nvim-0.13") == 1 and vim.opt.messagesopt:get().pager == nil then
    vim.opt.messagesopt:append({ pager = "<CR>" })
  end
  local ok, err = pcall(available.enable, { enable = enable })
  if not ok then
    -- Recover native command input if an experimental runtime fails to attach.
    pcall(available.enable, { enable = false })
    enabled = false
    last_error = tostring(err)
    vim.notify("UI2 could not be enabled: " .. tostring(err), vim.log.levels.WARN)
    return false
  end
  enabled, last_error = enable, nil
  return true
end

function M.status()
  return { enabled = enabled, options = vim.deepcopy(options), available = available ~= false,
    reason = last_error or (not enabled and "Disabled" or nil) }
end

---@param opts? ReaderFeatureOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  options = require("config.preferences").resolve("ui", opts)
  if initialized then apply(options.enabled); return end
  initialized = true
  local group = vim.api.nvim_create_augroup("ReaderUI", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "cmd", "msg", "pager", "dialog" },
    callback = function()
      vim.wo.number = false
      vim.wo.relativenumber = false
      vim.wo.cursorline = false
      vim.wo.signcolumn = "no"
      vim.wo.list = false
      vim.wo.statusline = ""
    end,
  })
  vim.api.nvim_create_user_command("UIToggle", function() apply(not enabled) end,
    { desc = "Toggle bundled command and message UI" })
  apply(options.enabled)
end

return M
