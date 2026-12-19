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

return M
