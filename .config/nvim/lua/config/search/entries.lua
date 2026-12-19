local M = { display = require("config.paths").display }

function M.encode(path, line, col, label, tag)
  local encoded = (tag and tag .. ":" or "") .. vim.base64.encode(path)
  return table.concat({ encoded, tostring(line), tostring(col), M.display(label) }, "\t")
end

function M.path(encoded)
  local tag, payload = encoded:match("^(%w+):(.*)$")
  local ok, path = pcall(vim.base64.decode, payload or encoded)
  if ok and not path:find("%z") then return path, tag end
end

function M.message(text)
  return "!\t0\t0\t" .. M.display(text)
end

function M.decode(record)
  local encoded, line, col, label = record:match("^([^\t]+)\t(%d+)\t(%d+)\t(.*)$")
  if not encoded then return nil end
  if encoded == "!" then return { message = label } end
  local path, tag = M.path(encoded)
  line, col = tonumber(line), tonumber(col)
  if not path or (path == "" and not tag) or line < 1 or col < 1 then return nil end
  return { path = path, tag = tag, lnum = line, col = col, text = label }
end

return M
