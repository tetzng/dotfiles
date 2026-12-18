-- Read-only current-line attribution. Pending work belongs to one window/cursor.
local M = {}
local paths = require("config.paths")
local ns = vim.api.nvim_create_namespace("reader_git_blame")
local options = { enabled = true, delay_ms = 400 }
local initialized, enabled, inserting = false, true, false
local generation, timer, job, target = 0, nil, nil, nil
local state, attached = { reason = "Not initialized" }, {}
local jobs = {}
local redraw_pending = false
local MAX_BYTES, MAX_LINES, MAX_OUTPUT = 1024 * 1024, 20000, 64 * 1024

local function valid(buf)
  return vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf)
end

local function stop_timer(value)
  if value and not value:is_closing() then value:stop(); value:close() end
end

local function stop_job(running)
  stop_timer(running.deadline); running.deadline = nil
  if not running.process then return end
  pcall(running.process.kill, running.process, 15)
  if running.killer then return end
  local killer = vim.uv.new_timer(); running.killer = killer
  killer:start(200, 0, function()
    stop_timer(killer); running.killer = nil
    if running.process then pcall(running.process.kill, running.process, 9) end
  end)
end

local function cancel()
  generation = generation + 1
  stop_timer(timer); timer = nil
  if job then stop_job(job); job = nil end
end

local function redraw()
  if redraw_pending then return end
  redraw_pending = true
  vim.schedule(function()
    redraw_pending = false
    -- Async metadata does not change buffer text, so cached screen lines must
    -- be invalidated for ephemeral marks to appear or disappear immediately.
    if initialized then vim.cmd.redraw({ bang = true }) end
  end)
end

local function publish(result)
  state = result
  if target then
    state.buffer, state.window, state.line = target.buf, target.win, target.row
    state.path = paths.display(target.name)
  end
  redraw()
end

local function suppress(reason)
  publish({ reason = reason })
end

local function current(token, captured)
  return initialized and enabled and token == generation and captured == target
    and valid(captured.buf) and vim.api.nvim_win_is_valid(captured.win)
    and vim.api.nvim_get_current_win() == captured.win
    and vim.api.nvim_get_current_buf() == captured.buf
    and vim.api.nvim_buf_get_name(captured.buf) == captured.name
    and vim.api.nvim_buf_get_changedtick(captured.buf) == captured.tick
    and vim.api.nvim_win_get_cursor(captured.win)[1] == captured.row
end

local function unavailable(captured)
  if not enabled then return "Disabled" end
  if inserting or vim.api.nvim_get_mode().mode:match("^[iR]") then return "Insert mode" end
  if not valid(captured.buf) then return "Buffer unavailable" end
  if vim.bo[captured.buf].buftype ~= "" or captured.name == "" then return "Not a file" end
  if vim.bo[captured.buf].modified then return "Unsaved changes" end
  if vim.bo[captured.buf].binary then return "Binary content" end
  local encoding = vim.bo[captured.buf].fileencoding
  if encoding ~= "" and encoding ~= "utf-8" then return "Unsupported encoding" end
  if vim.bo[captured.buf].fileformat == "mac" then return "Unsupported file format" end
end

-- Snapshot the visible UTF-8 buffer, including BOM and CRLF. Reading the worktree
-- instead could attribute stale visible lines against externally changed bytes.
local function contents(buf)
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

-- Both subprocess time and accumulated output have fixed upper bounds.
local function run(token, captured, cwd, args, input, callback, output_limit, large_reason)
  local argv = { "git", "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", cwd }
  vim.list_extend(argv, args)
  local chunks, size, overflow, read_error = {}, 0, false, false
  local running = {}
  local success, result = pcall(vim.system, argv, {
    stdin = input,
    stderr = false,
    env = { GIT_TERMINAL_PROMPT = "0", GIT_NO_LAZY_FETCH = "1" },
    stdout = function(err, data)
      if err then read_error = true end
      if not data or overflow then return end
      size = size + #data
      if size > (output_limit or MAX_OUTPUT) then
        overflow = true
        stop_job(running)
      else chunks[#chunks + 1] = data end
    end,
  }, function(out)
    stop_timer(running.deadline); stop_timer(running.killer)
    running.process, jobs[running] = nil, nil
    vim.schedule(function()
      if not current(token, captured) then return end
      if job == running then job = nil end
      local blocked = unavailable(captured)
      if blocked then suppress(blocked)
      elseif overflow then suppress(large_reason or "Git output too large")
      elseif running.expired then suppress("Git timed out")
      elseif read_error then suppress("Git output unavailable")
      else callback(out.code, table.concat(chunks)) end
    end)
  end)
  if not success then
    if current(token, captured) then suppress("Git unavailable") end
    return
  end
  running.process, job, jobs[running] = result, running, true
  local deadline = vim.uv.new_timer(); running.deadline = deadline
  deadline:start(2000, 0, function()
    running.expired = true
    stop_job(running)
  end)
end

local function label(text, length)
  local safe = paths.display(text)
  if vim.fn.strchars(safe) > length then return vim.fn.strcharpart(safe, 0, length) .. "…" end
  return safe
end

local function attribution(output)
  local oid = output:match("^(%x+) %d+ %d+")
  if not oid then suppress("Blame unavailable"); return end
  if oid:match("^0+$") then suppress("Uncommitted line"); return end
  local author, stamp, timezone, summary
  for line in output:gmatch("[^\n]+") do
    if line:sub(1, 1) == "\t" then break end
    author = line:match("^author (.*)$") or author
    stamp = line:match("^author%-time (.*)$") or stamp
    timezone = line:match("^author%-tz (.*)$") or timezone
    summary = line:match("^summary (.*)$") or summary
  end
  local timestamp = tonumber(stamp)
  local sign, hours, minutes
  if timezone then sign, hours, minutes = timezone:match("^([+-])(%d%d)(%d%d)$") end
  if not author or not summary or not timestamp or not sign or tonumber(hours) > 23 or tonumber(minutes) > 59 then
    suppress("Blame unavailable"); return
  end
  local offset = (tonumber(hours) * 60 + tonumber(minutes)) * 60 * (sign == "-" and -1 or 1)
  local success, date = pcall(os.date, "!%Y-%m-%d", timestamp + offset)
  if not success or not date then suppress("Blame unavailable"); return end
  author, summary = label(author, 64), label(summary, 180)
  publish({ commit = oid, author = author, date = date, summary = summary,
    text = "  " .. author .. " · " .. date .. " · " .. summary })
end

local function head_line(blob, text, captured)
  if blob:find("\0", 1, true) then return nil, "Binary content" end
  if vim.bo[captured.buf].fileformat == "dos" then
    blob, text = blob:gsub("\r\n", "\n"), text:gsub("\r\n", "\n")
  end
  local function lines(value)
    local result = vim.split(value, "\n", { plain = true })
    if value:sub(-1) == "\n" then result[#result] = nil end
    return result
  end
  local before, after = lines(blob), lines(text)
  if #before > MAX_LINES then return nil, "HEAD file too large" end
  local success, hunks = pcall(vim.text.diff, blob, text, { result_type = "indices", algorithm = "histogram" })
  if not success then return nil, "Line mapping unavailable" end
  local row, mapped = captured.row, captured.row
  for _, hunk in ipairs(hunks) do
    local _, old_count, start, count = unpack(hunk)
    if count > 0 and row >= start and row < start + count then return nil, "Uncommitted line" end
    if (count == 0 and row > start) or (count > 0 and row >= start + count) then
      mapped = mapped + old_count - count
    end
  end
  if before[mapped] ~= after[row] then return nil, "Line mapping unavailable" end
  if #hunks > 0 then
    -- Different occurrences of the same text may have different authors. Avoid
    -- guessing which occurrence survived an insertion/deletion elsewhere.
    for _, list in ipairs({ before, after }) do
      local matches = 0
      for _, line in ipairs(list) do if line == after[row] then matches = matches + 1 end end
      if matches > 1 then return nil, "Ambiguous line" end
    end
  end
  return mapped
end

local function inspect_head(token, captured, root, relative, text)
  run(token, captured, root, { "rev-parse", "--verify", "HEAD^{commit}" }, nil, function(commit_code, output)
    local commit = output:match("^(%x+)\n$")
    if commit_code ~= 0 or not commit then suppress("HEAD unavailable"); return end
    run(token, captured, root, { "ls-tree", "-z", commit, "--", relative }, nil, function(tree_code, tree)
      if tree_code ~= 0 then suppress("HEAD unavailable"); return end
      local mode, oid = tree:match("^(%d+) blob (%x+)\t")
      if not oid then suppress("Not in HEAD"); return end
      if mode ~= "100644" and mode ~= "100755" then suppress("Not a regular HEAD file"); return end
      run(token, captured, root, { "cat-file", "blob", oid }, nil, function(blob_code, blob)
        if blob_code ~= 0 then suppress("Blame unavailable"); return end
        local row, why = head_line(blob, text, captured)
        if not row then suppress(why); return end
        -- An explicit commit avoids Git's working-tree conversion path entirely.
        -- --contents invokes clean/process filters even with --no-textconv.
        run(token, captured, root, { "blame", "--line-porcelain", "--no-textconv", "-L",
          tostring(row) .. "," .. tostring(row), commit, "--", relative }, nil, function(blame_code, blame_output)
            if blame_code ~= 0 then suppress("Blame unavailable") else attribution(blame_output) end
          end)
      end, MAX_BYTES, "HEAD file too large")
    end)
  end)
end

local function conversion_reason(output, relative)
  local fields = vim.split(output, "\0", { plain = true })
  if #fields ~= 7 or fields[7] ~= "" or fields[1] ~= relative or fields[2] ~= "filter"
    or fields[4] ~= relative or fields[5] ~= "working-tree-encoding" then return "Git attributes unavailable" end
  if fields[3] ~= "unspecified" and fields[3] ~= "unset" then return "Git filter configured" end
  if fields[6] ~= "unspecified" and fields[6] ~= "unset" then return "Git encoding conversion" end
end

local function refresh(token, captured)
  if not current(token, captured) then return end
  local blocked = unavailable(captured)
  if blocked then suppress(blocked); return end
  if vim.fn.executable("git") ~= 1 then suppress("Git unavailable"); return end
  local text, why = contents(captured.buf)
  if not text then suppress(why); return end
  -- Resolve the directory only: a symlink is not interchangeable with its target.
  local directory = vim.uv.fs_realpath(vim.fs.dirname(captured.name))
  if not directory then suppress("Directory unavailable"); return end
  local path = directory .. "/" .. vim.fs.basename(captured.name)
  local stat = vim.uv.fs_lstat(path)
  if stat and stat.type == "link" then suppress("Symbolic link"); return end
  if not stat or stat.type ~= "file" then suppress("Not a regular file"); return end
  publish({ reason = "Updating", activity = "running" })
  run(token, captured, directory, { "rev-parse", "--show-toplevel" }, nil, function(code, output)
    if code ~= 0 then suppress("Not a Git repository"); return end
    local root = output:gsub("\n$", "")
    if path:sub(1, #root + 1) ~= root .. "/" then suppress("Path outside repository"); return end
    local relative = path:sub(#root + 2)
    run(token, captured, root, { "ls-files", "--stage", "-z", "--", relative }, nil, function(index_code, index)
      if index_code ~= 0 then suppress("Index unavailable"); return end
      if index == "" then suppress("Untracked file"); return end
      local mode, _, stage = index:match("^(%d+) (%x+) (%d+)\t")
      if stage ~= "0" then suppress("Unmerged index"); return end
      if mode ~= "100644" and mode ~= "100755" then suppress("Not a regular index file"); return end
      run(token, captured, root, { "check-attr", "-z", "filter", "working-tree-encoding", "--", relative }, nil,
        function(attribute_code, attributes)
          if attribute_code ~= 0 then suppress("Git attributes unavailable"); return end
          local why = conversion_reason(attributes, relative)
          if why then suppress(why) else inspect_head(token, captured, root, relative, text) end
        end)
    end)
  end)
end

local queue
local function attach(buf)
  if attached[buf] or not valid(buf) then return end
  attached[buf] = true
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not initialized then attached[buf] = nil; return true end
      if target and target.buf == buf then
        cancel(); suppress("Updating")
        vim.schedule(function() if initialized and vim.api.nvim_get_current_buf() == buf then queue() end end)
      end
    end,
    on_reload = function()
      if target and target.buf == buf then
        cancel(); suppress("Updating")
        vim.schedule(function() if initialized and vim.api.nvim_get_current_buf() == buf then queue() end end)
      end
    end,
    on_detach = function()
      attached[buf] = nil
      if target and target.buf == buf then cancel(); suppress("Buffer unavailable") end
    end,
  })
end

queue = function()
  if not initialized then return end
  cancel()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  target = { buf = buf, win = win, name = vim.api.nvim_buf_get_name(buf),
    row = vim.api.nvim_win_get_cursor(win)[1], tick = vim.api.nvim_buf_get_changedtick(buf) }
  local blocked = unavailable(target)
  if blocked then suppress(blocked); return end
  attach(buf)
  publish({ reason = "Updating", activity = "waiting" })
  local captured, token = target, generation
  local pending = vim.uv.new_timer(); timer = pending
  pending:start(options.delay_ms, 0, vim.schedule_wrap(function()
    if timer ~= pending then return end
    timer = nil; stop_timer(pending); refresh(token, captured)
  end))
end

local function colors()
  vim.api.nvim_set_hl(0, "ReaderGitBlame", { fg = require("config.theme").palette().overlay1 })
end

---@return table
function M.status()
  local result = vim.deepcopy(state)
  result.initialized, result.enabled, result.delay_ms = initialized, enabled, options.delay_ms
  result.options, result.pending = vim.deepcopy(options), timer ~= nil or job ~= nil
  return result
end

---@param opts? ReaderBlameOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  local resolved = require("config.preferences").resolve("blame", opts)
  options, enabled = resolved, resolved.enabled
  initialized, inserting = true, vim.api.nvim_get_mode().mode:match("^[iR]") ~= nil
  colors()
  local group = vim.api.nvim_create_augroup("ReaderGitBlame", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = colors })
  vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", callback = colors })
  vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "modified", callback = queue })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "CursorMoved", "BufFilePost", "BufWritePost",
    "FileChangedShellPost", "FocusGained", "ShellCmdPost" }, { group = group, callback = queue })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { group = group, callback = function()
    cancel(); suppress("Inactive window")
  end })
  vim.api.nvim_create_autocmd("InsertEnter", { group = group, callback = function()
    inserting = true; cancel(); suppress("Insert mode")
  end })
  vim.api.nvim_create_autocmd("InsertLeave", { group = group, callback = function()
    inserting = false; queue()
  end })
  vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, { group = group, callback = function(event)
    if target and target.buf == event.buf then cancel(); suppress("Buffer unavailable") end
  end })
  vim.api.nvim_create_autocmd("WinClosed", { group = group, callback = function(event)
    if target and target.win == tonumber(event.match) then cancel(); suppress("Window unavailable") end
  end })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function()
    initialized = false; cancel(); suppress("Stopped")
    for _, running in ipairs(vim.tbl_keys(jobs)) do
      stop_job(running)
      -- Exit is the final lifecycle boundary; reap owned processes while TERM
      -- can still clean up, then vim.system's wait bound enforces termination.
      if running.process then pcall(running.process.wait, running.process, 250) end
    end
    vim.api.nvim_set_decoration_provider(ns, {})
  end })
  vim.api.nvim_create_user_command("GitBlameToggle", function() enabled = not enabled; queue() end,
    { desc = "Toggle read-only current-line Git blame" })
  -- Ephemeral marks belong to this draw of the active window. A buffer-local
  -- persistent extmark would also appear in every inactive split of that file.
  vim.api.nvim_set_decoration_provider(ns, { on_win = function(_, win, buf)
    if state.text and target and win == target.win and buf == target.buf
      and current(generation, target) and not unavailable(target) then
      vim.api.nvim_buf_set_extmark(buf, ns, target.row - 1, 0, { ephemeral = true,
        virt_text = { { state.text, "ReaderGitBlame" } }, virt_text_pos = "eol", hl_mode = "combine", priority = 40 })
    end
    return false
  end })
  queue()
end

return M
