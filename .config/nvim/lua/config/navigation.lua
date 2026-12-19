local M = {}
local api = vim.api

function M.buffers()
  local buffers = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted and vim.bo[buf].buftype == "" then
      buffers[#buffers + 1] = { buf = buf, name = api.nvim_buf_get_name(buf), visit = vim.b[buf].reader_visit or 0 }
    end
  end
  table.sort(buffers, function(a, b)
    if a.visit == b.visit then return a.buf > b.buf end
    return a.visit > b.visit
  end)
  return buffers
end

local function close_buffer(buf, replacement)
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].modified then return end
  local wins = vim.fn.win_findbuf(buf)
  for _, win in ipairs(wins) do
    if vim.wo[win].winfixbuf then
      vim.notify("Cannot close a buffer pinned to a window.", vim.log.levels.WARN)
      return
    end
  end
  for _, win in ipairs(wins) do
    replacement = replacement or api.nvim_create_buf(true, false)
    api.nvim_win_set_buf(win, replacement)
  end
  if api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted and not vim.bo[buf].modified then
    vim.cmd.bdelete({ args = { tostring(buf) } })
  end
end

function M.close()
  if vim.bo.buftype ~= "" or not vim.bo.buflisted then return end
  if vim.bo.modified then
    vim.notify("Buffer has unsaved changes. Save it or use :bdelete! to discard them.", vim.log.levels.WARN)
    return
  end
  local current = api.nvim_get_current_buf()
  local replacement
  for _, item in ipairs(M.buffers()) do
    if item.buf ~= current and api.nvim_buf_is_loaded(item.buf) then replacement = item.buf; break end
  end
  close_buffer(current, replacement)
end

function M.others()
  if vim.bo.buftype ~= "" or not vim.bo.buflisted then return end
  local current = api.nvim_get_current_buf()
  for _, item in ipairs(M.buffers()) do
    if item.buf ~= current then close_buffer(item.buf, current) end
  end
end

function M.quickfix()
  local list = vim.fn.getqflist({ winid = 0, size = 0 })
  if list.winid ~= 0 then vim.cmd.cclose()
  elseif list.size > 0 then vim.cmd.copen()
  else vim.notify("Quickfix list is empty.") end
end

function M.zoom()
  if api.nvim_win_get_config(0).relative ~= "" then return end
  local saved = vim.t.reader_zoom
  if saved then
    vim.t.reader_zoom = nil
    if not vim.deep_equal(saved.layout, vim.fn.winlayout()) then
      vim.notify("Window layout changed. Previous sizes were discarded.")
      return
    end
    api.nvim_win_call(saved.win, function() vim.cmd(saved.restore) end)
  elseif vim.fn.winnr("$") > 1 then
    vim.t.reader_zoom = { win = api.nvim_get_current_win(), layout = vim.fn.winlayout(), restore = vim.fn.winrestcmd() }
    vim.cmd("resize")
    vim.cmd("vertical resize")
  end
end

return M
