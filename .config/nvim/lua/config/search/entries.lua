local M = { display = require("config.paths").display }

function M.encode(path, line, col, label, tag, matched_lines)
  local encoded = (tag and tag .. ":" or "") .. vim.base64.encode(path)
  local fields = { encoded, tostring(line), tostring(col), M.display(label) }
  if matched_lines then fields[5] = vim.base64.encode(matched_lines) end
  return table.concat(fields, "\t")
end

function M.path(encoded)
  local tag, payload = encoded:match("^([^:]+):(.*)$")
  local ok, path = pcall(vim.base64.decode, payload or encoded)
  if ok and not path:find("%z") then return path, tag end
end

function M.text_versions(query)
  local versions, query_id = {}, vim.fn.sha256(query)
  return function(path)
    if versions[path] == nil then
      local stat = vim.uv.fs_stat(path)
      versions[path] = stat and stat.type == "file" and table.concat({
        query_id, stat.dev, stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec, stat.ctime.sec, stat.ctime.nsec,
      }, ",") or false
    end
    return versions[path]
  end
end

function M.message(text)
  return "!\t0\t0\t" .. M.display(text)
end

function M.decode(record)
  local encoded, line, col, label, sample = record:match("^([^\t]+)\t(%d+)\t(%d+)\t([^\t]*)\t?(.*)$")
  if not encoded then return nil end
  if encoded == "!" then return { message = label } end
  local path, tag = M.path(encoded)
  line, col = tonumber(line), tonumber(col)
  if not path or (path == "" and not tag) or line < 1 or col < 1 then return nil end
  return { path = path, tag = tag, lnum = line, col = col, text = label, sample = sample }
end

return M
