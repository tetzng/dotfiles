local M = {}
local api, uv = vim.api, vim.uv
local tree = require("config.explorer.tree")
local native = require("config.explorer.native")
local buffers = require("config.explorer.buffers")
local MAX_ENTRIES, MAX_BYTES = 5000, 256 * 1024 * 1024
local PRIVATE_DIR_MODE = tonumber("700", 8)
local EXDEV = 18

local function same_file(a, b)
  return a and b and a.dev == b.dev and a.ino == b.ino and a.type == b.type and a.size == b.size
    and a.mtime.sec == b.mtime.sec and a.mtime.nsec == b.mtime.nsec
end

local function attempt(fn)
  local ok, value = pcall(fn)
  if ok then return value end
  return nil, tostring(value)
end

local function check(value, err)
  if not value then error(err or "File operation failed.", 0) end
  return value
end

local function absolute(path)
  check(type(path) == "string" and path:sub(1, 1) == "/" and not path:find("\0", 1, true), "An absolute path is required.")
  path = vim.fs.normalize(path, { expand_env = false })
  check(path ~= "/", "The filesystem root cannot be changed.")
  return path
end

local function path_with_real_parent(path)
  local parent = vim.fs.dirname(path)
  local stat = uv.fs_stat(parent)
  check(stat and stat.type == "directory", "Destination parent directory does not exist.")
  return check(uv.fs_realpath(parent)) .. "/" .. vim.fs.basename(path)
end

local function source(path)
  return check(uv.fs_lstat(path), "Source does not exist.")
end

local function resolve_from_existing_ancestor(path)
  local parent, suffix = path, ""
  while parent ~= "/" and not uv.fs_lstat(parent) do
    suffix = "/" .. vim.fs.basename(parent) .. suffix
    parent = vim.fs.dirname(parent)
  end
  local physical = check(uv.fs_realpath(parent), "Cannot resolve the buffer's parent: " .. parent)
  return (physical == "/" and "" or physical) .. suffix
end

local function source_buffers(src, stat)
  local physical = stat.type ~= "link" and uv.fs_realpath(src) or nil
  local matches = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "" then
      local name = api.nvim_buf_get_name(buf)
      if name == src or ((stat.type == "directory" or stat.type == "link") and tree.contains(src, name)) then
        matches[#matches + 1] = { buf = buf, old = name, suffix = name:sub(#src + 1) }
      elseif physical and name ~= "" then
        local resolved = resolve_from_existing_ancestor(name)
        if resolved == physical or (stat.type == "directory" and tree.contains(physical, resolved)) then
          matches[#matches + 1] = { buf = buf, old = name, suffix = resolved:sub(#physical + 1), alias = true }
        end
      end
    end
  end
  return matches
end

local function check_buffer_collisions(physical_dst, moves)
  local moving = {}
  for _, move in ipairs(moves or {}) do moving[move.buf] = true end
  local destination_key = check(native.path_key(physical_dst))
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if not moving[buf] and api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "" then
      local name = api.nvim_buf_get_name(buf)
      if name ~= "" then
        local key = check(native.path_key(resolve_from_existing_ancestor(name)))
        check(not tree.contains(destination_key, key), "A destination buffer is already open: " .. name)
      end
    end
  end
end

local function checked_destination(src, dst, stat)
  local physical_dst = path_with_real_parent(dst)
  if stat.type == "directory" then
    local physical_src = check(uv.fs_realpath(src))
    check(not tree.contains(physical_src, physical_dst), "A directory cannot be placed inside itself.")
  end
  return physical_dst
end

local function update_buffers(moves, revert)
  local saved = vim.o.eventignore
  vim.o.eventignore = "all"
  local ok, err = pcall(function()
    for _, move in ipairs(moves) do
      if api.nvim_buf_is_valid(move.buf) then check(buffers.rename(move.buf, revert and move.old or move.new)) end
    end
  end)
  vim.o.eventignore = saved
  if not ok then return nil, err end
  for _, move in ipairs(moves) do
    if api.nvim_buf_is_valid(move.buf) then
      pcall(api.nvim_exec_autocmds, "BufFilePost", { buffer = move.buf, modeline = false })
    end
  end
  return true
end

local function remove_copy_staging(path)
  local stat = uv.fs_lstat(path)
  if not stat then return end
  if stat.type == "directory" then
    local handle = check(uv.fs_scandir(path))
    while true do
      local name = uv.fs_scandir_next(handle)
      if not name then break end
      remove_copy_staging(path .. "/" .. name)
    end
    check(uv.fs_rmdir(path))
  else check(uv.fs_unlink(path)) end
end

local function scan(path)
  local entries, bytes, started = {}, 0, uv.hrtime()
  local function visit(full, relative)
    local stat = source(full)
    check(stat.type == "file" or stat.type == "directory" or stat.type == "link", "Cannot copy special files: " .. full)
    bytes = bytes + (stat.type == "file" and stat.size or 0)
    check(#entries < MAX_ENTRIES and bytes <= MAX_BYTES, "Copy limit reached (5,000 entries or 256 MiB); use a file manager for this item.")
    check(uv.hrtime() - started < 1000 * 1000 * 1000, "Directory scan took too long; use a file manager for this item.")
    local item = { path = full, relative = relative, stat = stat }
    if stat.type == "link" then item.link = check(uv.fs_readlink(full)) end
    entries[#entries + 1] = item
    if stat.type == "directory" then
      local handle = check(uv.fs_scandir(full))
      while true do
        local name = uv.fs_scandir_next(handle)
        if not name then break end
        visit(full .. "/" .. name, relative .. "/" .. name)
      end
    end
  end
  visit(path, "")
  return entries
end

local function unchanged(item)
  local stat = uv.fs_lstat(item.path)
  return same_file(stat, item.stat)
end

function M.create(path, kind)
  return attempt(function()
    path = absolute(path)
    check_buffer_collisions(path_with_real_parent(path))
    check(kind == "file" or kind == "directory", "Unknown item type.")
    if kind == "directory" then check(uv.fs_mkdir(path, 493))
    else
      local fd = check(uv.fs_open(path, "wx", 420))
      check(uv.fs_close(fd))
    end
    return path
  end)
end

function M.copy(src, dst)
  return attempt(function()
    src, dst = absolute(src), absolute(dst)
    local stat = source(src)
    local physical_dst = checked_destination(src, dst, stat)
    check(not uv.fs_lstat(dst), "Destination already exists.")
    check_buffer_collisions(physical_dst)
    local entries = scan(src)
    local staging = check(uv.fs_mkdtemp(vim.fs.dirname(dst) .. "/.nvim-copy-XXXXXX"))
    local payload = staging .. "/item"
    local ok, err = pcall(function()
      for _, item in ipairs(entries) do
        check(unchanged(item), "Source changed during copy.")
        local target = payload .. item.relative
        if item.stat.type == "directory" then check(uv.fs_mkdir(target, PRIVATE_DIR_MODE))
        elseif item.stat.type == "link" then check(uv.fs_symlink(item.link, target))
        else check(uv.fs_copyfile(item.path, target, { excl = true })) end
        check(unchanged(item), "Source changed during copy.")
      end
      for i = #entries, 1, -1 do
        local item = entries[i]
        check(unchanged(item), "Source changed during copy.")
        if item.stat.type ~= "link" then check(uv.fs_chmod(payload .. item.relative, item.stat.mode % 4096)) end
      end
      check(native.rename(payload, dst))
    end)
    local cleaned, cleanup_err = pcall(remove_copy_staging, staging)
    if not ok then error(tostring(err) .. (cleaned and "" or " Partial copy retained at " .. staging .. ": " .. tostring(cleanup_err)), 0) end
    if not cleaned then vim.notify("Empty copy staging directory remains: " .. staging, vim.log.levels.WARN) end
    return dst
  end)
end

function M.move(src, dst)
  return attempt(function()
    src, dst = absolute(src), absolute(dst)
    check(src ~= dst, "Source and destination are the same.")
    local stat = source(src)
    local physical_dst = checked_destination(src, dst, stat)
    local existing = uv.fs_lstat(dst)
    -- RENAME_EXCL supports case-only renames, but rejects distinct hardlinks.
    if existing then
      check(existing.dev == stat.dev and existing.ino == stat.ino and src:lower() == dst:lower(), "Destination already exists.")
    end
    local moves = source_buffers(src, stat)
    check_buffer_collisions(physical_dst, moves)
    for _, move in ipairs(moves) do
      move.new = (move.alias and physical_dst or dst) .. move.suffix
      check(buffers.preflight(move.buf))
    end
    local moved, err, code = native.rename(src, dst)
    if not moved then
      if code == EXDEV then error("Cross-volume moves are not supported; the source is unchanged. Copy the item first.", 0) end
      error(err, 0)
    end
    local updated, update_err = update_buffers(moves)
    if not updated then
      local rolled_back, rollback_err = native.rename(dst, src)
      if rolled_back then update_buffers(moves, true) end
      error("Could not update open buffers: " .. tostring(update_err)
        .. (rolled_back and " The move was undone." or " The item is at " .. dst .. ": " .. tostring(rollback_err)), 0)
    end
    return dst
  end)
end

local function trash_root()
  return vim.fn.stdpath("data") .. "/explorer-trash"
end

local function discard_empty_trash_record(dir)
  local _, _, code = uv.fs_lstat(dir .. "/item")
  if code ~= "ENOENT" then return end
  uv.fs_unlink(dir .. "/record.json")
  uv.fs_rmdir(dir)
end

local function write_record(path, record)
  local text = vim.json.encode(record)
  local fd = check(uv.fs_open(path, "wx", 384))
  local count, err = uv.fs_write(fd, text, 0)
  local synced, sync_err = uv.fs_fsync(fd)
  local closed, close_err = uv.fs_close(fd)
  check(count == #text, err or "Could not write trash record.")
  check(synced, sync_err); check(closed, close_err)
end

local function record(id)
  check(type(id) == "string" and id:match("^entry%-%w+$"), "Invalid trash entry.")
  local dir = trash_root() .. "/" .. id
  local metadata = dir .. "/record.json"
  local stat = uv.fs_lstat(metadata)
  check(stat and stat.type == "file" and stat.size <= 65536, "Trash record is unavailable.")
  local fd = check(uv.fs_open(metadata, "r", 0))
  local text, err = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  local entry = vim.json.decode(check(text, err))
  check(entry.version == 1 and type(entry.deleted_at) == "number", "Invalid trash record.")
  entry.original = absolute(entry.original)
  entry.id, entry.stored = id, dir .. "/item"
  check(uv.fs_lstat(entry.stored), "Trash item is unavailable.")
  return entry
end

function M.trash(path)
  return attempt(function()
    path = absolute(path)
    local stat = source(path)
    vim.fn.mkdir(trash_root(), "p", PRIVATE_DIR_MODE)
    local root = check(uv.fs_realpath(trash_root()))
    check(not tree.contains(path, root) and not tree.contains(root, path), "The Explorer trash cannot be trashed.")
    local moves = source_buffers(path, stat)
    for _, move in ipairs(moves) do
      check(not vim.bo[move.buf].modified, "Unsaved buffer must be saved or closed first: " .. move.old)
    end
    local dir = check(uv.fs_mkdtemp(root .. "/entry-XXXXXX"))
    local item = { version = 1, original = path, deleted_at = os.time(), kind = stat.type }
    local success, err = pcall(function()
      write_record(dir .. "/record.json", item)
      check(M.move(path, dir .. "/item"))
    end)
    if not success then
      discard_empty_trash_record(dir)
      error(err, 0)
    end
    for _, move in ipairs(moves) do
      if api.nvim_buf_is_valid(move.buf) and not vim.bo[move.buf].modified then
        pcall(api.nvim_buf_delete, move.buf, { force = false })
      end
    end
    item.id, item.stored = vim.fs.basename(dir), dir .. "/item"
    return item
  end)
end

function M.trash_entries()
  local entries = {}
  local handle = uv.fs_scandir(trash_root())
  if not handle then return entries end
  while true do
    local name = uv.fs_scandir_next(handle)
    if not name then break end
    local ok, entry = pcall(record, name)
    if ok then entries[#entries + 1] = entry end
    if #entries >= MAX_ENTRIES then break end
  end
  table.sort(entries, function(a, b) return a.deleted_at > b.deleted_at or (a.deleted_at == b.deleted_at and a.id > b.id) end)
  return entries
end

function M.restore(id)
  return attempt(function()
    local item = record(id)
    check(M.move(item.stored, item.original))
    discard_empty_trash_record(vim.fs.dirname(item.stored))
    return item.original
  end)
end

return M
