local M = {}
local api = vim.api
local reading = { number = false, relativenumber = false, signcolumn = "no", list = false, wrap = true, linebreak = true }

function M.editor()
  return vim.bo.buftype == "" and not vim.wo.diff and not vim.wo.previewwindow
    and api.nvim_win_get_config(0).relative == ""
end

local function restore()
  local saved = vim.w.reader_view
  if not saved then return end
  if saved.buf == api.nvim_get_current_buf() then
    for option, value in pairs(saved.options) do vim.wo[0][0][option] = value end
  end
  vim.w.reader_view = nil
end

local function toggle()
  if not M.editor() then return end
  if vim.w.reader_view then restore(); return end
  local saved = {}
  for option, value in pairs(reading) do
    saved[option] = vim.wo[option]
    vim.wo[0][0][option] = value
  end
  vim.w.reader_view = { buf = api.nvim_get_current_buf(), options = saved }
end

local function wrap(event)
  if vim.w.reader_view and vim.w.reader_view.buf ~= event.buf then vim.w.reader_view = nil end
  if not M.editor() or vim.w.reader_view then return end
  local win = tostring(api.nvim_get_current_win())
  local windows = vim.b.reader_wrap_windows or {}
  if event.event == "BufWinEnter" and windows[win] then return end
  local prose = (vim.bo.filetype == "markdown" or vim.bo.filetype == "text")
    and not require("config.files").large_size(0)
  vim.wo[0][0].wrap, vim.wo[0][0].linebreak = prose, prose
  for id in pairs(windows) do
    if not api.nvim_win_is_valid(tonumber(id)) then windows[id] = nil end
  end
  windows[win] = true
  vim.b.reader_wrap_windows = windows
end

function M.setup()
  local group = api.nvim_create_augroup("ReaderReading", { clear = true })
  local function on(events, callback) api.nvim_create_autocmd(events, { group = group, callback = callback }) end
  local active = api.nvim_get_current_win()
  on({ "FileType", "BufWinEnter" }, wrap)
  on("BufLeave", restore)
  on("WinLeave", function()
    if M.editor() then vim.wo[0][0].cursorline = false end
  end)
  on("WinNew", function()
    if M.editor() and api.nvim_win_is_valid(active) and api.nvim_win_get_buf(active) == api.nvim_get_current_buf() then
      vim.w.reader_view = vim.w[active].reader_view
    end
  end)
  on({ "WinEnter", "BufWinEnter" }, function(event)
    if event.event == "WinEnter" then active = api.nvim_get_current_win() end
    if M.editor() then vim.wo[0][0].cursorline = active == api.nvim_get_current_win() end
  end)
  on("InsertEnter", function()
    if M.editor() and vim.wo.relativenumber then
      vim.w.reader_relative = true
      vim.wo[0][0].relativenumber = false
    end
  end)
  on("ModeChanged", function()
    if not vim.w.reader_relative or vim.v.event.new_mode:match("^[iR]") then return end
    if M.editor() then vim.wo[0][0].relativenumber = true end
    vim.w.reader_relative = nil
  end)
  on("TextYankPost", function()
    if M.editor() then (vim.hl.hl_op or vim.hl.on_yank)() end
  end)
  api.nvim_create_user_command("RelativeNumberToggle", function()
    if not M.editor() or vim.w.reader_view then return end
    vim.wo[0][0].number, vim.wo[0][0].relativenumber = true, not vim.wo.relativenumber
  end, { desc = "Toggle relative line numbers outside Insert mode" })
  api.nvim_create_user_command("ReadingToggle", toggle, { desc = "Toggle a simplified reading view" })
end

return M
