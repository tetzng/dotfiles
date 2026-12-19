local MAX_BYTES, MAX_LINES = 1024 * 1024, 20000
local M = { max_bytes = MAX_BYTES, max_lines = MAX_LINES }

function M.contents(buf)
  local count = vim.api.nvim_buf_line_count(buf)
  if count > MAX_LINES or vim.api.nvim_buf_get_offset(buf, count) > MAX_BYTES then
    return nil, "Buffer too large"
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, line in ipairs(lines) do
    if line:find("\0", 1, true) then return nil, "Binary content" end
  end
  local newline = vim.bo[buf].fileformat == "dos" and "\r\n" or "\n"
  local empty = #lines == 1 and lines[1] == ""
    and vim.api.nvim_buf_call(buf, function() return vim.fn.wordcount().bytes == 0 end)
  if empty then return nil, "Empty file" end
  local text = table.concat(lines, newline)
  if vim.bo[buf].endofline then text = text .. newline end
  if vim.bo[buf].bomb then text = "\239\187\191" .. text end
  if #text > MAX_BYTES then return nil, "Buffer too large" end
  return text
end

function M.head_range(blob, text, buf, first, last)
  if blob:find("\0", 1, true) then return nil, "Binary content" end
  if vim.bo[buf].fileformat == "dos" then
    blob, text = blob:gsub("\r\n", "\n"), text:gsub("\r\n", "\n")
  end
  local _, breaks = blob:gsub("\n", "")
  if breaks > MAX_LINES then return nil, "HEAD file too large" end
  local function lines(value)
    local result = vim.split(value, "\n", { plain = true })
    if value:sub(-1) == "\n" then result[#result] = nil end
    return result
  end
  local before, after = lines(blob), lines(text)
  if #before > MAX_LINES then return nil, "HEAD file too large" end
  if first < 1 or first > last or last > #after then return nil, "Invalid line range" end
  local success, hunks = pcall(vim.text.diff, blob, text, { result_type = "indices", algorithm = "histogram" })
  if not success then return nil, "Line mapping unavailable" end
  local mapped = first
  for _, hunk in ipairs(hunks) do
    local _, old_count, start, count = unpack(hunk)
    if (count > 0 and first < start + count and last >= start) or (count == 0 and first <= start and last > start) then
      return nil, "Uncommitted line"
    end
    if (count == 0 and first > start) or (count > 0 and first >= start + count) then
      mapped = mapped + old_count - count
    end
  end
  for row = first, last do
    if before[mapped + row - first] ~= after[row] then return nil, "Line mapping unavailable" end
  end
  if #hunks > 0 then
    local selection = "\n" .. table.concat(after, "\n", first, last) .. "\n"
    for _, list in ipairs({ before, after }) do
      local haystack = "\n" .. table.concat(list, "\n") .. "\n"
      local start = haystack:find(selection, 1, true)
      if start and haystack:find(selection, start + 1, true) then return nil, "Ambiguous line" end
    end
  end
  return mapped
end

function M.conversion_reason(output, relative)
  local fields = vim.split(output, "\0", { plain = true })
  if #fields ~= 7 or fields[7] ~= "" or fields[1] ~= relative or fields[2] ~= "filter"
    or fields[4] ~= relative or fields[5] ~= "working-tree-encoding" then return "Git attributes unavailable" end
  if fields[3] ~= "unspecified" and fields[3] ~= "unset" then return "Git filter configured" end
  if fields[6] ~= "unspecified" and fields[6] ~= "unset" then return "Git encoding conversion" end
end

return M
