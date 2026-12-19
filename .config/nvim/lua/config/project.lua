local M = {}
local api, uv = vim.api, vim.uv
local paths = require("config.paths")
local directory = vim.fn.stdpath("state") .. "/reader-projects"
local max_bytes = 128 * 1024

function M.root()
  local file = api.nvim_buf_get_name(0)
  if file == "" or vim.bo.buftype ~= "" then
    local dir = vim.b.explorer_root or vim.fn.getcwd()
    local real = uv.fs_realpath(dir)
    if not real then return end
    return uv.fs_realpath(paths.git_root(dir .. "/.git") or paths.git_root(real .. "/.git") or real)
  end
  return uv.fs_realpath(require("config.explorer.navigation").root(file))
end

function M.file(root, name)
  if root then return paths.history_file(name, root) end
end

local function filename(root, kind)
  return directory .. "/" .. vim.fn.sha256(root) .. "." .. kind .. ".json"
end

function M.read(root, kind)
  if not root then return end
  local path = filename(root, kind)
  local stat, _, code = uv.fs_lstat(path)
  if not stat and code == "ENOENT" then return {} end
  if not stat or stat.type ~= "file" or stat.size > max_bytes then return end
  local ok, data = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")) end)
  if ok and type(data) == "table" then return data end
end

function M.write(root, kind, value)
  local ok, data = pcall(vim.json.encode, value)
  if not ok or #data > max_bytes then return false end
  if not pcall(vim.fn.mkdir, directory, "p", tonumber("700", 8)) then return false end
  local fd, temp = uv.fs_mkstemp(directory .. "/write-XXXXXX")
  if not fd then return false end
  local size = uv.fs_write(fd, data, 0)
  local closed = uv.fs_close(fd)
  if size == #data and closed and uv.fs_rename(temp, filename(root, kind)) then return true end
  uv.fs_unlink(temp)
  return false
end

function M.pins(root)
  local files = M.read(root, "pins")
  if not files or not vim.islist(files) or #files > 200 then return end
  for _, file in ipairs(files) do
    if type(file) ~= "string" or file:find("%z") then return end
  end
  return files
end

function M.toggle()
  local root = M.root()
  local file = vim.bo.buftype == "" and M.file(root, api.nvim_buf_get_name(0))
  if not file then vim.notify("Cannot pin this file."); return end
  local list = M.pins(root)
  if not list then vim.notify("Pin list unavailable."); return end
  local index = vim.fn.index(list, file)
  if index >= 0 then table.remove(list, index + 1)
  elseif #list < 200 then list[#list + 1] = file
  else vim.notify("Project pin limit reached."); return end
  if not M.write(root, "pins", list) then vim.notify("Could not save pins."); return end
  vim.notify(index >= 0 and "File unpinned." or "File pinned.")
end

return M
