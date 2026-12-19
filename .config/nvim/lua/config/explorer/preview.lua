local M = {}
local api, uv = vim.api, vim.uv
local LIMIT = 32 * 1024

function M.close(view)
  if view.preview_event then pcall(api.nvim_del_autocmd, view.preview_event) end
  local win = view.preview
  view.preview, view.preview_event = nil, nil
  if win and api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
end

local function sample(path)
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then return end
  local fd = uv.fs_open(path, uv.constants.O_RDONLY + uv.constants.O_NONBLOCK, 0)
  if not fd then return end
  local data = uv.fs_read(fd, LIMIT, 0)
  uv.fs_close(fd)
  if not data or data:find("%z") then return end
  local lines = vim.split(data:gsub("\r\n", "\n"), "\n", { plain = true })
  if stat.size > LIMIT then lines[#lines + 1] = "[Preview truncated]" end
  return lines
end

function M.toggle(view, entry)
  if view.preview and api.nvim_win_is_valid(view.preview) then return M.close(view) end
  M.close(view)
  if not entry or not entry.path or entry.directory then return end
  local width, height = math.min(88, vim.o.columns - 6), math.min(24, vim.o.lines - 6)
  if width < 12 or height < 2 then return end
  local lines = sample(entry.path)
  if not lines then
    vim.notify("No saved text preview available.", vim.log.levels.INFO)
    return
  end
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  view.preview = api.nvim_open_win(buf, false, {
    relative = "editor", row = 1, col = vim.o.columns - width - 3, width = width,
    height = math.min(height, #lines), focusable = false, mouse = false, style = "minimal",
    border = "rounded", title = " Saved text ",
  })
  view.preview_event = api.nvim_create_autocmd({ "CursorMoved", "BufLeave", "WinLeave" }, {
    buffer = view.buf, once = true, callback = function() M.close(view) end,
  })
end

return M
