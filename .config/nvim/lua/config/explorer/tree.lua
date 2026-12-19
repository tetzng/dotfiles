local M = {}
local uv = vim.uv
local MAX_ENTRIES = 2000

function M.contains(root, path)
  return path == root or path:sub(1, #root + (root == "/" and 0 or 1)) == (root == "/" and root or root .. "/")
end

function M.is_cycle(root, path)
  local seen = {}
  while path and M.contains(root, path) do
    local resolved = uv.fs_realpath(path)
    if resolved then
      if seen[resolved] then return true end
      seen[resolved] = true
    end
    if path == root then break end
    path = vim.fs.dirname(path)
  end
  return false
end

function M.stamp(path, callback)
  local function done(err, stat)
    local value = stat and table.concat({ stat.dev, stat.ino, stat.mtime.sec, stat.mtime.nsec,
      stat.ctime.sec, stat.ctime.nsec }, "/") or err
    vim.schedule(function() callback(value) end)
  end
  local request, err = uv.fs_stat(path, done)
  if not request then done(err) end
end

function M.read(path, callback)
  local request, start_error = uv.fs_scandir(path, function(err, handle)
    local entries, limited = {}, false
    if not err then
      while true do
        local name, kind = uv.fs_scandir_next(handle)
        if not name then break end
        if name ~= ".git" then
          if #entries >= MAX_ENTRIES then limited = true; break end
          local full = vim.fs.joinpath(path, name)
          if not kind or kind == "unknown" then
            local stat = uv.fs_lstat(full)
            kind = stat and stat.type or kind
          end
          local link = kind == "link"
          if link then
            local stat = uv.fs_stat(full)
            kind = stat and stat.type or kind
          end
          entries[#entries + 1] = { name = name, path = full, parent = path, directory = kind == "directory",
            link = link, hidden = name:sub(1, 1) == "." }
        end
      end
      table.sort(entries, function(a, b)
        if a.directory ~= b.directory then return a.directory end
        if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
        return a.name < b.name
      end)
    end
    vim.schedule(function() callback(entries, err, limited) end)
  end)
  if not request then vim.schedule(function() callback({}, start_error or "Could not read directory") end) end
end

return M
