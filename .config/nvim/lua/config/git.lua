local M = {}
local ns = vim.api.nvim_create_namespace("reader_git")
---@type ReaderGitOptions
local options = require("config.preferences").initial("git")
local states, enabled, initialized = {}, options.enabled, false
local poll, last_ms
local files = require("config.files")
local MAX_BYTES, MAX_LINES = files.max_bytes, files.max_lines

local function valid(buf) return vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf) end
local function stop_timer(timer)
  if timer and not timer:is_closing() then timer:stop(); timer:close() end
end
local function cancel(s)
  s.generation = s.generation + 1
  stop_timer(s.timer); s.timer = nil
  if s.job then pcall(s.job.kill, s.job, 15); s.job = nil end
end
local function publish(buf, s, result)
  if not valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  s.hunks = {}
  vim.b[buf].reader_git = result
  vim.cmd.redrawstatus()
end
local function reason(buf, s, message, branch)
  publish(buf, s, { branch = branch, added = 0, changed = 0, removed = 0, reason = message })
end

local function run(s, generation, cwd, args, callback)
  local argv = { "git", "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", cwd }
  vim.list_extend(argv, args)
  local chunks, size, overflow, job = {}, 0, false
  vim.uv.update_time()
  local ok, result = pcall(vim.system, argv, {
    timeout = 2000,
    stderr = false,
    env = { GIT_TERMINAL_PROMPT = "0", GIT_NO_LAZY_FETCH = "1" },
    stdout = function(err, data)
      if err then overflow = true end
      if not data then return end
      size = size + #data
      if size > MAX_BYTES then
        overflow = true
        if job then pcall(job.kill, job, 15) end
      elseif not overflow then chunks[#chunks + 1] = data end
    end,
  }, function(out)
    vim.schedule(function()
      if s.generation ~= generation then return end
      s.job = nil
      callback(out.code, table.concat(chunks), overflow)
    end)
  end)
  if not ok then callback(-1, "", false); return end
  job, s.job = result, result
end

local function line_text(buf)
  if files.large_size(buf) then return nil end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  -- Neovim represents both a zero-byte file and a single empty line as {""}.
  -- wordcount observes the internal empty-buffer flag that the line API omits.
  if #lines == 1 and lines[1] == "" and vim.api.nvim_buf_call(buf, function() return vim.fn.wordcount().bytes == 0 end) then
    return ""
  end
  local text = table.concat(lines, "\n")
  if vim.bo[buf].endofline then text = text .. "\n" end
  if #text > MAX_BYTES then return nil end
  return text
end

local function paint(buf, s, baseline, text, branch, started)
  if not valid(buf) then return end
  if not vim.bo[buf].binary then
    local encoding = vim.bo[buf].fileencoding
    local utf8 = encoding == "" or encoding == "utf-8"
    local raw = baseline
    if not utf8 then
      local ok, decoded = pcall(vim.iconv, raw, encoding, "utf-8")
      if not ok or decoded == nil then reason(buf, s, "Index encoding unavailable", branch); return end
      if #decoded > MAX_BYTES then reason(buf, s, "Index file too large", branch); return end
      local reversible, original = pcall(vim.iconv, decoded, "utf-8", encoding)
      if not reversible or original ~= raw then reason(buf, s, "Index encoding unavailable", branch); return end
      baseline = decoded
    end
    if vim.bo[buf].bomb then
      -- Some iconv encodings consume a BOM, others retain it as U+FEFF.
      -- Probe only the actual leading signature, preserving a literal second
      -- U+FEFF in the file's text in either case.
      for _, bom in ipairs({ "\0\0\254\255", "\255\254\0\0", "\239\187\191", "\254\255", "\255\254" }) do
        if raw:sub(1, #bom) == bom then
          local ok, decoded = true, bom
          if not utf8 then ok, decoded = pcall(vim.iconv, bom, encoding, "utf-8") end
          if ok and decoded == "\239\187\191" and baseline:sub(1, 3) == decoded then baseline = baseline:sub(4)
          elseif not ok or (decoded ~= "" and decoded ~= "\239\187\191") then
            reason(buf, s, "Index encoding unavailable", branch); return
          end
          break
        end
      end
    end
  end
  if baseline:find("\0", 1, true) or text:find("\0", 1, true) then
    reason(buf, s, "Binary content", branch); return
  end
  if vim.bo[buf].fileformat == "dos" then baseline = baseline:gsub("\r\n", "\n") end
  local _, lines = baseline:gsub("\n", "")
  if lines > MAX_LINES then reason(buf, s, "Index file too large", branch); return end
  local ok, hunks = pcall(vim.text.diff, baseline, text, { result_type = "indices", algorithm = "histogram" })
  if not ok then reason(buf, s, "Diff unavailable", branch); return end
  local counts = { branch = branch, added = 0, changed = 0, removed = 0 }
  publish(buf, s, counts)
  s.hunks, s.baseline = hunks, baseline
  local last_row = vim.api.nvim_buf_line_count(buf) - 1
  local function sign(row, text_sign, hl)
    vim.api.nvim_buf_set_extmark(buf, ns, math.max(0, math.min(last_row, row)), 0,
      { sign_text = text_sign, sign_hl_group = hl, priority = 12 })
  end
  for _, h in ipairs(hunks) do
    local changed = math.min(h[2], h[4])
    counts.changed = counts.changed + changed
    counts.added = counts.added + math.max(0, h[4] - h[2])
    counts.removed = counts.removed + math.max(0, h[2] - h[4])
    for i = 0, h[4] - 1 do
      sign(h[3] - 1 + i, i < changed and "~" or "+", i < changed and "ReaderGitChange" or "ReaderGitAdd")
    end
    if h[2] > h[4] then sign(h[4] == 0 and h[3] - 1 or h[3] + h[4] - 2, "_", "ReaderGitDelete") end
  end
  vim.b[buf].reader_git = counts
  vim.cmd.redrawstatus()
  last_ms = (vim.uv.hrtime() - started) / 1e6
end

local function refresh(buf)
  local s = states[buf]
  if not s or not valid(buf) then return end
  cancel(s)
  if not enabled then s.root = nil; reason(buf, s, "Disabled"); return end
  local name = vim.api.nvim_buf_get_name(buf)
  if name ~= s.name then s.root = nil end
  if vim.bo[buf].buftype ~= "" or name == "" then reason(buf, s, "Not a file"); return end
  local started = vim.uv.hrtime()
  local text = line_text(buf)
  if not text then reason(buf, s, "Buffer too large"); return end
  local directory = vim.uv.fs_realpath(vim.fs.dirname(name))
  if not directory then s.root = nil; reason(buf, s, "Directory unavailable"); return end
  local path = directory .. "/" .. vim.fs.basename(name)
  local stat = vim.uv.fs_lstat(path)
  if stat and stat.type == "link" then reason(buf, s, "Symbolic link"); return end
  local generation, tick = s.generation, vim.api.nvim_buf_get_changedtick(buf)
  local function current()
    return states[buf] == s and s.generation == generation and valid(buf)
      and vim.api.nvim_buf_get_name(buf) == name and vim.api.nvim_buf_get_changedtick(buf) == tick
  end
  run(s, generation, directory, { "rev-parse", "--show-toplevel" }, function(code, output)
    if not current() then return end
    if code ~= 0 then s.root = nil; reason(buf, s, "Not a Git repository"); return end
    local root = output:gsub("\n$", "")
    if path:sub(1, #root + 1) ~= root .. "/" then s.root = nil; reason(buf, s, "Path outside repository"); return end
    s.root, s.name = root, name
    local relative = path:sub(#root + 2)
    run(s, generation, root, { "symbolic-ref", "--short", "-q", "HEAD" }, function(branch_code, branch_output)
      if not current() then return end
      local branch = branch_code == 0 and branch_output:gsub("\n$", "") or "detached"
      run(s, generation, root, { "ls-files", "--stage", "-z", "--", relative }, function(index_code, index)
        if not current() then return end
        if index_code ~= 0 then reason(buf, s, "Index unavailable", branch); return end
        if index == "" then reason(buf, s, "Untracked file", branch); return end
        local mode, oid, stage = index:match("^(%d+) (%x+) (%d+)\t")
        if not oid or stage ~= "0" then reason(buf, s, "Unmerged index", branch); return end
        if mode ~= "100644" and mode ~= "100755" then reason(buf, s, "Not a regular index file", branch); return end
        run(s, generation, root, { "cat-file", "blob", oid }, function(blob_code, blob, large)
          if not current() then return end
          if large then reason(buf, s, "Index file too large", branch)
          elseif blob_code ~= 0 then reason(buf, s, "Index content unavailable", branch)
          else
            s.tick, s.relative, s.index = tick, relative, index
            paint(buf, s, blob, text, branch, started)
          end
        end)
      end)
    end)
  end)
end

local function queue(buf)
  local s = states[buf]
  if not s or not valid(buf) then return end
  cancel(s)
  if enabled and files.large_size(buf) then reason(buf, s, "Buffer too large"); return end
  publish(buf, s, { added = 0, changed = 0, removed = 0, reason = enabled and "Updating" or "Disabled" })
  if not enabled then return end
  local timer = vim.uv.new_timer(); s.timer = timer
  timer:start(160, 0, vim.schedule_wrap(function()
    if s.timer == timer then s.timer = nil; stop_timer(timer); refresh(buf) end
  end))
end

local function attach(buf)
  if not valid(buf) or vim.bo[buf].buftype ~= "" then return end
  if not states[buf] then
    local s = { generation = 0, hunks = {} }; states[buf] = s
    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function() vim.schedule(function() if states[buf] == s then queue(buf) end end) end,
      on_detach = function() cancel(s); states[buf] = nil end,
    })
  end
  queue(buf)
end

local function target_hunk(buf)
  local s = states[buf]
  if not s or #s.hunks == 0 then vim.notify("No Git changes in this buffer", vim.log.levels.INFO); return end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local best, distance
  for _, h in ipairs(s.hunks) do
    local d = math.abs(math.max(1, h[3]) - row)
    if not distance or d < distance then best, distance = h, d end
  end
  return s, best
end

local function navigate(direction)
  if vim.wo.diff then vim.cmd.normal({ direction > 0 and "]c" or "[c", bang = true }); return end
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1]
  local s = states[buf]
  if not s or #s.hunks == 0 then return end
  local rows = {}
  for _, h in ipairs(s.hunks) do rows[#rows + 1] = math.max(1, math.min(vim.api.nvim_buf_line_count(buf), h[3])) end
  for _ = 1, vim.v.count1 do
    local next_row = direction > 0 and rows[1] or rows[#rows]
    if direction > 0 then
      for _, r in ipairs(rows) do if r > row then next_row = r; break end end
    else
      for i = #rows, 1, -1 do if rows[i] < row then next_row = rows[i]; break end end
    end
    row = next_row
  end
  vim.api.nvim_win_set_cursor(0, { row, 0 })
end

local listing = { generation = 0 }

local function list_key()
  return vim.fn.getqflist({ id = 0, changedtick = 0 })
end

local function project_hunks()
  cancel(listing)
  local source = vim.api.nvim_get_current_buf()
  local current = states[source]
  local previous = list_key()
  local own = vim.fn.getqflist({ context = 0 }).context == "reader.git.hunks"
  local function empty(message)
    if own then vim.fn.setqflist({}, "r", { items = {}, title = "Loaded Git changes" }) end
    vim.notify(message)
  end
  if not enabled or not current or not current.root or current.name ~= vim.api.nvim_buf_get_name(source) then
    return empty("No project Git snapshot available.")
  end
  local root = current.root
  local function eligible(buf, s)
    return valid(buf) and vim.bo[buf].buflisted and s.root == root and #s.hunks > 0
      and s.tick == vim.api.nvim_buf_get_changedtick(buf) and s.name == vim.api.nvim_buf_get_name(buf)
  end
  local args, candidates = { "ls-files", "--stage", "-z", "--" }, {}
  for buf, s in pairs(states) do
    if eligible(buf, s) then
      args[#args + 1] = s.relative
      candidates[buf] = s
    end
  end
  local no_changes = "No current changes in loaded project files."
  if not next(candidates) then return empty(no_changes) end
  run(listing, listing.generation, root, args, function(code, index, large)
    if source ~= vim.api.nvim_get_current_buf() or states[source] ~= current
      or current.root ~= root or current.name ~= vim.api.nvim_buf_get_name(source)
      or not vim.deep_equal(previous, list_key()) then return end
    if code ~= 0 or large then return empty("Could not verify the Git index.") end
    local tracked, items = {}, {}
    for entry in index:gmatch("[^%z]+") do tracked[entry .. "\0"] = true end
    for buf, s in pairs(candidates) do
      if states[buf] == s and eligible(buf, s) and tracked[s.index] then
        for _, h in ipairs(s.hunks) do
          local row = math.max(1, math.min(vim.api.nvim_buf_line_count(buf), h[3]))
          items[#items + 1] = { bufnr = buf, lnum = row, col = 1, text = ("Index to buffer  -%d +%d"):format(h[2], h[4]) }
        end
      end
    end
    if #items == 0 then return empty(no_changes) end
    table.sort(items, function(a, b)
      if a.bufnr == b.bufnr then return a.lnum < b.lnum end
      return states[a.bufnr].name < states[b.bufnr].name
    end)
    vim.fn.setqflist({}, own and "r" or " ", { title = "Loaded Git changes", context = "reader.git.hunks", items = items })
    vim.notify(("%d change locations. Use :cfirst, ]q and [q."):format(#items))
  end)
end

local function conflict(backward)
  if vim.bo.buftype ~= "" then return end
  local pattern = [[^\%(<\{7,}\||\{7,}\|=\{7,}\|>\{7,}\)\%(\s\|$\)]]
  for _ = 1, vim.v.count1 do
    if vim.fn.search(pattern, backward and "bw" or "w") == 0 then
      vim.notify("No conflict markers.")
      return
    end
  end
  if vim.w.reader_conflicts then return end
  local win = vim.api.nvim_get_current_win()
  local id = vim.fn.matchadd("ReaderConflict", pattern)
  vim.w.reader_conflicts = id
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { once = true, buffer = 0, callback = function()
    if not vim.api.nvim_win_is_valid(win) then return end
    pcall(vim.fn.matchdelete, id, win)
    vim.w[win].reader_conflicts = nil
  end })
end

local function preview()
  local buf = vim.api.nvim_get_current_buf()
  local s, h = target_hunk(buf)
  if not s then return end
  local before = vim.split(s.baseline, "\n", { plain = true })
  local after = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local lines = { ("@@ -%d,%d +%d,%d @@ (index -> buffer)"):format(h[1], h[2], h[3], h[4]) }
  for i = h[1], h[1] + h[2] - 1 do
    if #lines >= 201 then break end
    lines[#lines + 1] = "-" .. (before[i] or "")
  end
  for i = h[3], h[3] + h[4] - 1 do
    if #lines >= 201 then break end
    lines[#lines + 1] = "+" .. (after[i] or "")
  end
  if h[2] + h[4] > 200 then lines[#lines + 1] = "... preview truncated ..." end
  local width = 30
  for _, line in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(line)) end
  local pbuf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, lines)
  vim.bo[pbuf].filetype, vim.bo[pbuf].modifiable, vim.bo[pbuf].bufhidden = "diff", false, "wipe"
  local win = vim.api.nvim_open_win(pbuf, true, { relative = "cursor", row = 1, col = 0,
    width = math.max(1, math.min(width, vim.o.columns - 4)), height = math.max(1, math.min(#lines, math.floor(vim.o.lines / 2))),
    border = "rounded", style = "minimal", title = " Git hunk ", title_pos = "center" })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function() if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end end,
      { buffer = pbuf, silent = true, desc = "Close Git preview" })
  end
end

local function visible()
  local seen = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if not seen[buf] then
      seen[buf] = true
      if states[buf] then
        if not states[buf].job and not states[buf].timer then refresh(buf) end
      else attach(buf) end
    end
  end
end

local function set_enabled(value)
  cancel(listing)
  enabled = value
  stop_timer(poll); poll = nil
  for buf, s in pairs(states) do
    cancel(s)
    if valid(buf) then reason(buf, s, enabled and "Updating" or "Disabled") end
  end
  if enabled then
    visible()
    poll = vim.uv.new_timer()
    poll:start(options.poll_interval_ms, options.poll_interval_ms, vim.schedule_wrap(visible))
  end
end

function M.status()
  local current = vim.b.reader_git or {}
  return { enabled = enabled, options = vim.deepcopy(options), reason = not enabled and "Disabled" or current.reason,
    last_ms = last_ms, branch = current.branch, added = current.added, changed = current.changed, removed = current.removed }
end

---@param opts? ReaderGitOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  if opts ~= nil then options = require("config.preferences").resolve("git", opts) end
  if initialized then set_enabled(options.enabled); return end
  initialized = true
  local function colors()
    local palette = require("config.theme").palette()
    vim.api.nvim_set_hl(0, "ReaderGitAdd", { fg = palette.green })
    vim.api.nvim_set_hl(0, "ReaderGitChange", { fg = palette.yellow })
    vim.api.nvim_set_hl(0, "ReaderGitDelete", { fg = palette.red })
    vim.api.nvim_set_hl(0, "ReaderConflict", { link = "DiffText" })
  end
  colors()
  local group = vim.api.nvim_create_augroup("ReaderGit", { clear = true })
  require("config.theme").on_change(group, colors)
  vim.api.nvim_create_autocmd({ "BufEnter", "BufFilePost", "BufWritePost", "FileChangedShellPost" }, {
    group = group, callback = function(event) attach(event.buf) end,
  })
  vim.api.nvim_create_autocmd("FocusGained", { group = group, callback = visible })
  vim.api.nvim_create_autocmd("TabEnter", { group = group, callback = function()
    vim.schedule(function() if enabled then visible() end end)
  end })
  vim.api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(event)
    local s = states[event.buf]; if s then cancel(s); states[event.buf] = nil end
  end })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function()
    stop_timer(poll)
    cancel(listing)
    for _, s in pairs(states) do cancel(s) end
  end })
  vim.api.nvim_create_user_command("GitRefresh", function() attach(vim.api.nvim_get_current_buf()); refresh(vim.api.nvim_get_current_buf()) end,
    { desc = "Refresh index-to-buffer Git changes" })
  vim.api.nvim_create_user_command("GitToggle", function()
    set_enabled(not enabled)
  end, { desc = "Toggle read-only Git signs" })
  vim.api.nvim_create_user_command("GitHunks", project_hunks, { desc = "List changes across loaded project files" })
  vim.keymap.set("n", "]x", function() conflict(false) end, { desc = "Next conflict marker" })
  vim.keymap.set("n", "[x", function() conflict(true) end, { desc = "Previous conflict marker" })
  vim.api.nvim_create_user_command("GitPreview", preview, { desc = "Preview nearest index-to-buffer Git hunk" })
  vim.keymap.set("n", "]c", function() navigate(1) end, { desc = "Next Git hunk", silent = true })
  vim.keymap.set("n", "[c", function() navigate(-1) end, { desc = "Previous Git hunk", silent = true })
  vim.keymap.set("n", "<leader>gp", preview, { desc = "Preview Git hunk" })
  set_enabled(options.enabled)
  attach(vim.api.nvim_get_current_buf())
end

return M
