local M = { max_lines = 20000, max_bytes = 1024 * 1024, markdown_lines = 5000, markdown_bytes = 512 * 1024 }
local api = vim.api
local sensitive = require("config.paths").sensitive

function M.large_size(buf, filetype)
  local count = api.nvim_buf_line_count(buf)
  local bytes = api.nvim_buf_get_offset(buf, count)
  if count > M.max_lines or bytes > M.max_bytes then return bytes end
  if (filetype or vim.bo[buf].filetype) == "markdown"
    and (count > M.markdown_lines or bytes > M.markdown_bytes) then return bytes end
end

local function protect_undo(event)
  local path = event.match
  if path ~= "" and vim.bo[event.buf].buftype == "" and (sensitive(path) or sensitive(vim.fn.resolve(path))) then
    vim.bo[event.buf].undofile = false
  end
end

local function on_read(event)
  local buf = event.buf
  if vim.bo[buf].buftype ~= "" or not M.large_size(buf, "markdown") then return end
  local ft = vim.filetype.match({ filename = event.file }) or ""
  if not M.large_size(buf, ft) then return end
  vim.cmd.setfiletype("largefile")
  vim.cmd.setlocal({ args = { "filetype=" .. ft }, mods = { noautocmd = true } })
  vim.bo[buf].syntax = ""
end

local function check_current(event)
  local buf = event.buf
  if api.nvim_get_current_buf() ~= buf or vim.bo.buftype ~= "" or vim.bo.modified or not vim.o.autoread then return end
  if vim.fn.filereadable(api.nvim_buf_get_name(buf)) == 1 then vim.cmd.checktime(tostring(buf)) end
end

function M.setup()
  local group = api.nvim_create_augroup("ReaderFiles", { clear = true })
  api.nvim_create_autocmd({ "BufReadPre", "BufNewFile", "BufFilePost", "BufWritePre" },
    { group = group, callback = protect_undo })
  api.nvim_create_autocmd("BufReadPost", { group = group, callback = on_read })
  api.nvim_create_autocmd("CursorHold", { group = group, callback = vim.schedule_wrap(check_current) })
end

return M
