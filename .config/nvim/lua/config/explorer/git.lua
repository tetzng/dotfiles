-- Saved Git status for the tree. Never stage files or refresh the index on disk.
local M = {}
local MAX_BYTES, MAX_RECORDS, MAX_PATHS = 2 * 1024 * 1024, 10000, 20000

function M.cancel(state)
  state.generation = (state.generation or 0) + 1
  if state.job then pcall(state.job.kill, state.job, 15); state.job = nil end
end

local function run(state, generation, cwd, args, callback)
  local argv = { "git", "--no-optional-locks", "--literal-pathspecs", "-C", cwd, "-c", "core.fsmonitor=false" }
  vim.list_extend(argv, args)
  local chunks, size, limited, job = {}, 0, false
  local ok, result = pcall(vim.system, argv, {
    timeout = 2000, stderr = false, env = { GIT_TERMINAL_PROMPT = "0" },
    stdout = function(err, data)
      if err then limited = true end
      if not data then return end
      size = size + #data
      if size > MAX_BYTES then
        limited = true
        if job then pcall(job.kill, job, 15) end
      elseif not limited then chunks[#chunks + 1] = data end
    end,
  }, function(out)
    vim.schedule(function()
      if state.generation ~= generation then return end
      state.job = nil
      callback(out.code, table.concat(chunks), limited)
    end)
  end)
  if not ok then callback(-1, "", false); return end
  job, state.job = result, result
end

local function flags(xy)
  if xy == "??" then return { untracked = true } end
  if xy == "!!" then return { ignored = true } end
  if xy:find("U", 1, true) or xy == "AA" or xy == "DD" then return { conflict = true } end
  local x, y = xy:sub(1, 1), xy:sub(2, 2)
  return { staged = x ~= " ", modified = y == "M" or y == "T" or y == "A",
    deleted = x == "D" or y == "D", renamed = x == "R" or y == "R",
    copied = x == "C" or y == "C" }
end

local function parse(output, repo)
  local entries, ignored_dirs, count, paths = {}, {}, 0, 0
  local function merge(path, status)
    if not entries[path] then entries[path] = {}; paths = paths + 1 end
    if paths > MAX_PATHS then return false end
    -- A staged removal may coexist with an ignored worktree copy. Keep its
    -- change flags, and the flags aggregated to its parents, visible.
    if status.ignored and next(entries[path]) and not entries[path].ignored then return true end
    if not status.ignored then entries[path].ignored = nil end
    for flag, value in pairs(status) do if value then entries[path][flag] = true end end
    return true
  end
  local function add(relative, status, parents_only)
    -- Porcelain -z is literal and root-relative, including whitespace/newlines.
    local directory = relative:sub(-1) == "/"
    relative = relative:gsub("/$", "")
    if relative == "" or relative:sub(1, 1) == "/" then return false end
    local depth = 0
    for segment in relative:gmatch("[^/]+") do
      depth = depth + 1
      if depth > 128 or segment == ".." or segment == "." then return false end
    end
    local path = repo .. "/" .. relative
    if not parents_only and not merge(path, status) then return false end
    if status.ignored then
      -- --ignored=matching collapses ignored directories, except those with
      -- tracked descendants. Remember the prefix without dimming ancestors.
      if directory then ignored_dirs[path] = true end
      return true
    end
    local parent = vim.fs.dirname(path)
    while parent and #parent >= #repo do
      if not merge(parent, status) then return false end
      if parent == repo then break end
      parent = vim.fs.dirname(parent)
    end
    return true
  end
  local position = 1
  local function token()
    local last = output:find("\0", position, true)
    if not last then return end
    local value = output:sub(position, last - 1)
    position = last + 1
    return value
  end
  while position <= #output do
    local record = token()
    count = count + 1
    if not record or #record < 4 or record:sub(3, 3) ~= " " or count > MAX_RECORDS then return end
    local xy = record:sub(1, 2)
    local status = flags(xy)
    if not add(record:sub(4), status) then return end
    if xy:find("[RC]") then
      local original = token()
      if not original then return end
      -- A copy does not change the source; a rename affects its parent folder.
      if xy:find("R", 1, true) and not add(original, status, true) then return end
    end
  end
  return entries, ignored_dirs
end

function M.refresh(state, root, callback, opts)
  M.cancel(state)
  local generation = state.generation
  local show_ignored = not opts or opts.show_ignored ~= false
  local previous_entries, previous_dirs, previous_reason = state.entries or {}, state.ignored_dirs or {}, state.reason
  if state.root ~= root then state.entries, state.ignored_dirs, state.repo, state.reason = {}, {}, nil, nil end
  state.root, state.physical_root = root, vim.uv.fs_realpath(root)
  state.ready = false
  local function done(entries, reason, ignored_dirs)
    state.entries, state.ignored_dirs, state.reason, state.ready = entries or {}, ignored_dirs or {}, reason, true
    callback(previous_reason ~= reason or not vim.deep_equal(previous_entries, state.entries)
      or not vim.deep_equal(previous_dirs, state.ignored_dirs))
  end
  run(state, generation, root, { "rev-parse", "--show-toplevel" }, function(code, output, limited)
    if code ~= 0 or limited then
      state.repo = nil
      done(nil, (limited or code ~= 128) and "Git unavailable" or nil)
      return
    end
    state.repo = output:gsub("\n$", "")
    local args = { "status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none" }
    if show_ignored then args[#args + 1] = "--ignored=matching" end
    run(state, generation, root, args,
      function(status, text, overflow)
        if overflow then done(nil, "Git status limit reached")
        elseif status ~= 0 then done(nil, "Git unavailable")
        else
          local entries, ignored_dirs = parse(text, state.repo)
          done(entries, not entries and "Git status limit reached" or nil, ignored_dirs)
        end
      end)
  end)
end

function M.status(state, path)
  if not state or not state.physical_root or not state.entries then return end
  local prefix = state.root == "/" and "/" or state.root .. "/"
  if path ~= state.root and path:sub(1, #prefix) ~= prefix then return end
  -- Resolve the root alias once. Descendant symlinks retain their Git identity.
  local actual = state.physical_root .. path:sub(#state.root + 1)
  if state.entries[actual] then return state.entries[actual] end
  -- A directory marker applies to newly opened children without another Git
  -- scan. Symlink leaves have no trailing slash and never become prefixes.
  local parent = vim.fs.dirname(actual)
  local depth = 0
  while parent and state.repo and #parent >= #state.repo and depth < 128 do
    if state.ignored_dirs and state.ignored_dirs[parent] then return { ignored = true } end
    if parent == state.repo then break end
    parent, depth = vim.fs.dirname(parent), depth + 1
  end
end

return M
