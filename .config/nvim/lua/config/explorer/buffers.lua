-- Preserve the editor state of a physically moved file, including :write safety.
local M = {}
local api, uv = vim.api, vim.uv
local baselines, approvals, write_attempts, initialized = {}, {}, {}, false

local function same_file(a, b)
  if not a or not b then return a == b end
  return a.dev == b.dev and a.ino == b.ino and a.type == b.type and a.size == b.size
    and a.mode == b.mode and a.mtime.sec == b.mtime.sec and a.mtime.nsec == b.mtime.nsec
end

local function remember(buf)
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then return end
  local path = api.nvim_buf_get_name(buf)
  if path ~= "" then baselines[buf] = { path = path, stat = uv.fs_stat(path) }; approvals[buf] = nil end
end

function M.setup()
  if initialized then return end
  initialized = true
  local group = api.nvim_create_augroup("ExplorerBufferFiles", { clear = true })
  api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = group, callback = function(event) remember(event.buf) end,
  })
  api.nvim_create_autocmd("BufWritePre", { group = group, callback = function(event)
    local path = api.nvim_buf_get_name(event.buf)
    write_attempts[event.buf] = { path = path, stat = uv.fs_stat(path) }
  end })
  api.nvim_create_autocmd("BufWritePost", { group = group, callback = function(event)
    local attempt = write_attempts[event.buf]; write_attempts[event.buf] = nil
    -- BufWritePost also runs after "no" at an overwrite prompt, even for an
    -- originally unmodified buffer. Only an actual completed disk write may
    -- acknowledge an external file change. Ambiguous saves stay conservative.
    if attempt and not vim.bo[event.buf].modified and attempt.path == api.nvim_buf_get_name(event.buf)
      and not same_file(attempt.stat, uv.fs_stat(attempt.path)) then remember(event.buf) end
  end })
  api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(event)
    baselines[event.buf], approvals[event.buf], write_attempts[event.buf] = nil, nil, nil
  end })
end

local function has_custom_writer(buf, path)
  for _, event in ipairs(api.nvim_get_autocmds({ event = "BufWriteCmd" })) do
    if event.buffer then
      if event.buffer == buf then return true end
    else
      local ok, pattern = pcall(vim.fn.glob2regpat, event.pattern)
      if not ok or vim.fn.match(path, pattern) >= 0 or vim.fn.match(vim.fs.basename(path), pattern) >= 0 then return true end
    end
  end
  return false
end

-- Called before filesystem mutation. A real read/save is the only operation
-- that advances this baseline; a warning or failed retry never acknowledges it.
function M.preflight(buf)
  approvals[buf] = nil
  if not api.nvim_buf_is_valid(buf) then return nil, "Buffer no longer exists." end
  if vim.bo[buf].buftype ~= "" then return nil, "Only normal file buffers can be renamed." end
  local path = api.nvim_buf_get_name(buf)
  if has_custom_writer(buf, path) then return nil, "A custom write handler owns this buffer; rename it with that handler." end
  local disk = uv.fs_stat(path)
  if api.nvim_buf_is_loaded(buf) then
    local baseline = baselines[buf]
    if not baseline or baseline.path ~= path then
      if disk then return nil, "Read baseline unavailable; reload or save the file before renaming it." end
    elseif not same_file(baseline.stat, disk) then
      return nil, "File changed since the last read or save; reload or save it before renaming."
    end
  end
  approvals[buf] = { path = path, stat = disk }
  return true
end

local function ignore_except(event)
  local ignored = {}
  for _, name in ipairs(vim.fn.getcompletion("", "event")) do
    if name ~= event then ignored[#ignored + 1] = name end
  end
  return table.concat(ignored, ",")
end

-- The caller moves the file first, then calls this helper. No file bytes are
-- written: a temporary BufWriteCmd intercepts the native write bookkeeping.
-- acwrite makes a suppressed/missing interceptor fail closed with E676.
function M.rename(buf, path)
  if not api.nvim_buf_is_valid(buf) then return nil, "Buffer no longer exists." end
  local old = api.nvim_buf_get_name(buf)
  local approved = approvals[buf]
  if not approved or approved.path ~= old then return nil, "Buffer rename requires a successful preflight before moving the file." end
  if not same_file(approved.stat, uv.fs_stat(path)) then return nil, "File changed while it was being moved." end
  if has_custom_writer(buf, path) then return nil, "A custom write handler owns the destination buffer." end
  local previous_ignore, previous_type = vim.o.eventignore, vim.bo[buf].buftype
  local writer
  vim.o.eventignore = "all"
  local success, err = pcall(function()
    api.nvim_buf_set_name(buf, path)
    if not api.nvim_buf_is_loaded(buf) then return end
    api.nvim_buf_call(buf, function()
      vim.bo[buf].buftype = "acwrite"
      local handled = false
      writer = api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = function() handled = true end })
      vim.o.eventignore = ignore_except("BufWriteCmd")
      api.nvim_cmd({ cmd = "write", bang = true, mods = { keepalt = true, keepjumps = true, lockmarks = true } }, {})
      vim.o.eventignore = "all"
      assert(handled, "Native buffer metadata repair was not intercepted.")
    end)
  end)
  vim.o.eventignore = "all"
  if writer then pcall(api.nvim_del_autocmd, writer) end
  if api.nvim_buf_is_valid(buf) then vim.bo[buf].buftype = previous_type end
  if not success and api.nvim_buf_is_valid(buf) then pcall(api.nvim_buf_set_name, buf, old) end
  vim.o.eventignore = previous_ignore
  if not success then return nil, tostring(err) end
  -- Keep approval for an immediate transaction rollback of the same inode.
  approved.path = path
  if baselines[buf] then baselines[buf].path = path end
  return true
end

return M
