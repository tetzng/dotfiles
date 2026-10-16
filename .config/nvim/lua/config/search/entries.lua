-- The filename is an opaque field; the human-readable label is never parsed.
local M = { display = require("config.paths").display }

function M.encode(path, line, col, label)
  return table.concat({ vim.base64.encode(path), tostring(line), tostring(col), M.display(label) }, "\t")
end

function M.message(text)
  return "!\t0\t0\t" .. M.display(text)
end

function M.decode(record)
  local encoded, line, col, label = record:match("^([^\t]+)\t(%d+)\t(%d+)\t(.*)$")
  if not encoded then return nil end
  if encoded == "!" then return { message = label } end
  local ok, path = pcall(vim.base64.decode, encoded)
  line, col = tonumber(line), tonumber(col)
  if not ok or path == "" or path:find("%z") or line < 1 or col < 1 then return nil end
  return { path = path, lnum = line, col = col, text = label }
end

return M
