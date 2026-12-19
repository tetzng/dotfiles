local M = {}
local entries = require("config.search.entries")
local paths = require("config.paths")
local worker = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/search/worker.lua"
local PRIVATE_DIR_MODE = tonumber("700", 8)
local active, previous
local titles = { files = "Files", grep = "Search", literal = "Literal", changed = "Changes",
  recent = "Recent", buffers = "Buffers", modified = "Modified", lines = "Lines", pins = "Pins", jumps = "Jumps" }

local function notify(message)
  vim.notify(message, vim.log.levels.WARN, { title = "Search" })
end

local function dimensions()
  if vim.o.columns < 40 or vim.o.lines < 12 then return nil end
  local width = math.max(36, math.floor(vim.o.columns * 0.9))
  local height = math.max(8, math.floor((vim.o.lines - vim.o.cmdheight - 2) * 0.85))
  return { relative = "editor", width = width, height = height,
    row = math.floor((vim.o.lines - height - 2) / 2), col = math.floor((vim.o.columns - width) / 2),
    style = "minimal", border = "rounded" }
end

local function cleanup(session)
  session.done = true
  if active == session then active = nil end
  if session.group then pcall(vim.api.nvim_del_augroup_by_id, session.group) end
  if session.job then pcall(vim.fn.jobstop, session.job) end
  if session.win and vim.api.nvim_win_is_valid(session.win) then
    pcall(vim.api.nvim_win_close, session.win, true)
  end
  if session.buf and vim.api.nvim_buf_is_valid(session.buf) then
    pcall(vim.api.nvim_buf_delete, session.buf, { force = true })
  end
  vim.fn.delete(session.temp, "rf")
  if vim.api.nvim_win_is_valid(session.origin) then vim.api.nvim_set_current_win(session.origin) end
  vim.cmd.stopinsert()
end

function M.close()
  if active then cleanup(active) end
end

local function matches_buffer(entry, buffers)
  local buf = buffers[entry.path] or vim.fn.bufadd(entry.path)
  if buf == 0 then return false end
  buffers[entry.path] = buf
  if not vim.api.nvim_buf_is_loaded(buf) then return true end
  local ok, expected = pcall(vim.base64.decode, entry.sample)
  if not ok then return false end
  if vim.bo[buf].fileformat == "dos" then expected = expected:gsub("\r\n", "\n") end
  expected = expected:gsub("\n$", "")
  local _, extra = expected:gsub("\n", "")
  local last = entry.lnum + extra
  if last > vim.api.nvim_buf_line_count(buf) then return false end
  local current = vim.api.nvim_buf_get_lines(buf, entry.lnum - 1, last, false)
  if table.concat(current, "\n") ~= expected then return false end
  entry.bufnr, entry.path = buf, nil
  return true
end

local function selected(result, session, query)
  local ending = result:find("\0", 1, true)
  if not ending then return "", {} end
  local action, choices = result:sub(1, ending - 1), {}
  local live = session.mode == "grep" or session.mode == "literal"
  local version, stale = live and entries.text_versions(query) or nil, false
  local buffers = {}
  local function valid(entry)
    if session.buffers then return require("config.search.sources").resolve(session, entry) end
    if not paths.searchable(session.mode, session.root, entry.path) then return false end
    if entry.tag ~= (version and version(entry.path)) or vim.fn.filereadable(entry.path) == 0 then return false end
    return not live or matches_buffer(entry, buffers)
  end
  for record in result:sub(ending + 1):gmatch("([^%z]+)%z") do
    local entry = entries.decode(record)
    if entry and entry.message then notify(entry.message)
    elseif entry and not valid(entry) then stale = true
    elseif entry then choices[#choices + 1] = entry end
  end
  if stale then notify("Skipped stale search results. Search again to refresh.") end
  return action, choices
end

local function open_result(action, choices, session)
  if #choices == 0 then return end
  if action == "ctrl-q" or #choices > 1 then
    local items = {}
    for _, entry in ipairs(choices) do
      items[#items + 1] = { bufnr = entry.bufnr, filename = entry.path, lnum = entry.lnum, col = entry.col, text = entry.text }
    end
    vim.fn.setqflist({}, " ", { title = "Search: " .. entries.display(session.root), items = items })
    if action == "ctrl-q" then vim.cmd.copen(); return end
  end
  local entry = choices[1]
  local ok, err = pcall(function()
    if vim.bo.buftype ~= "" then
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_get_config(win).relative == "" and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" then
          vim.api.nvim_set_current_win(win)
          break
        end
      end
      if vim.bo.buftype ~= "" then vim.cmd.vnew() end
    end
    local buf = entry.bufnr or vim.fn.bufadd(entry.path)
    if not entry.bufnr then vim.bo[buf].buflisted = true end
    local command = ({ ["ctrl-v"] = "vsplit", ["ctrl-x"] = "split", ["ctrl-t"] = "tabnew" })[action]
    if command then vim.api.nvim_cmd({ cmd = command }, {}) end
    vim.api.nvim_set_current_buf(buf)
    if session.mode ~= "grep" and session.mode ~= "literal" and session.mode ~= "lines"
      and session.mode ~= "jumps" then return end
    local line = math.min(entry.lnum, vim.api.nvim_buf_line_count(0))
    local text = vim.api.nvim_buf_get_lines(0, line - 1, line, false)[1] or ""
    vim.api.nvim_win_set_cursor(0, { line, math.min(entry.col - 1, #text) })
    vim.cmd("normal! zz")
  end)
  if not ok then notify("Could not open file: " .. tostring(err)) end
end

local function modified_paths(session)
  local files, physical = {}, vim.uv.fs_realpath(session.root)
  local function remember(file)
    local path = require("config.explorer.navigation").under(session.root, file, physical)
    if path then files[#files + 1] = vim.base64.encode(path) end
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].modified and vim.bo[buf].buftype == "" then
      local file = vim.api.nvim_buf_get_name(buf)
      if file ~= "" then
        remember(file)
        local target = vim.uv.fs_realpath(file)
        if target and target ~= file then remember(target) end
      end
    end
  end
  if #files == 0 then return "" end
  local path = session.temp .. "/modified"
  vim.fn.writefile(files, path)
  return path
end

local start

local function finish(session, code)
  if session.done then return end
  local diagnostic = ""
  if code ~= 0 and code ~= 1 and code ~= 130 and vim.api.nvim_buf_is_valid(session.buf) then
    diagnostic = table.concat(vim.api.nvim_buf_get_lines(session.buf, 0, -1, false), " "):sub(1, 1000)
  end
  local result = ""
  local file = io.open(session.temp .. "/result", "rb")
  if file then result = file:read(8 * 1024 * 1024 + 32768) or ""; file:close() end
  cleanup(session)
  if code == 0 or code == 1 then
    local query, records = result:match("^([^%z]*)%z(.*)$")
    if not query then return end
    local opts = { mode = session.mode, cwd = session.root, ignored = session.ignored, query = query,
      extension = session.extension, line_buf = session.line_buf }
    if vim.startswith(records, "alt-i\0") then
      opts.ignored = not opts.ignored
      return start(session.mode, opts)
    elseif vim.startswith(records, "alt-r\0") then
      return start(session.mode == "grep" and "literal" or "grep", opts)
    end
    if query ~= "" then previous = opts end
    if code == 0 and not vim.startswith(records, "esc\0") then
      local action, choices = selected(records, session, query)
      open_result(action, choices, session)
    end
  elseif code ~= 1 and code ~= 130 then
    notify("Search UI exited (code " .. code .. "): " .. diagnostic)
  end
end

start = function(mode, opts)
  opts = opts or {}
  if opts.extension and not opts.extension:match("^[%w][%w_.+-]*$") then
    notify("Enter a file extension such as lua or test.js.")
    return
  end
  local query = opts.query or ""
  if query:find("%z") or #query > 16384 then notify("Search needs text up to 16 KiB without NUL bytes."); return end
  local fzf = vim.fn.exepath("fzf")
  local needs_rg = mode == "files" or mode == "grep" or mode == "literal"
  local rg = needs_rg and vim.fn.exepath("rg") or ""
  if fzf == "" or (needs_rg and rg == "") or (mode == "changed" and vim.fn.executable("git") == 0) then
    notify("Missing search dependency. Run :checkhealth config to check dependencies.")
    return
  end
  local config = dimensions()
  if not config then notify("Search requires a window of at least 40 columns and 12 lines."); return end
  local root = opts.cwd
  if not root or root == "" then
    local filename = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
    root = vim.b.explorer_root or paths.git_root(filename) or vim.fn.getcwd()
  end
  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"), { expand_env = false })
  if vim.fn.isdirectory(root) == 0 then notify("Search directory not found: " .. entries.display(root)); return end
  if mode == "changed" then
    root = paths.git_root(vim.fs.joinpath(root, ".git"))
    if not root then notify("Not in a Git repository."); return end
  end
  M.close()
  local session = { temp = vim.fn.tempname(), root = root, origin = vim.api.nvim_get_current_win(),
    mode = mode, ignored = opts.ignored, line_buf = opts.line_buf, extension = opts.extension }
  local created, err = vim.uv.fs_mkdir(session.temp, PRIVATE_DIR_MODE)
  if not created then notify("Could not create a temporary search directory: " .. tostring(err)); return end
  active = session
  local ok, failure = pcall(function()
    local source = 'exec "$NVIM_SEARCH_NVIM" -l "$NVIM_SEARCH_WORKER" "$NVIM_SEARCH_MODE" "$NVIM_SEARCH_ROOT" "$NVIM_SEARCH_QUERY" "$NVIM_SEARCH_IGNORED"'
    if not needs_rg and mode ~= "changed" then
      local message = require("config.search.sources").prepare(session)
      if message then cleanup(session); notify(message); return end
      source = 'exec /bin/cat "$NVIM_SEARCH_INPUT"'
    end
    local scope = opts.extension and (" *." .. opts.extension) or ""
    local toggles = needs_rg and ",alt-i" or ""
    if mode == "grep" or mode == "literal" then toggles = toggles .. ",alt-r" end
    config.title = " " .. titles[mode] .. scope .. (opts.ignored and " (include ignored)" or "") .. " "
    config.title_pos = "center"
    session.buf = vim.api.nvim_create_buf(false, true)
    session.win = vim.api.nvim_open_win(session.buf, true, config)
    vim.bo[session.buf].bufhidden = "wipe"
    vim.keymap.set("t", "<C-q>", "<C-q>", { buffer = session.buf, desc = "Send selected results to quickfix" })
    vim.keymap.set("n", "q", M.close, { buffer = session.buf, desc = "Close search" })
    local args = {
      "/bin/sh", "-c", 'umask 077; exec "$NVIM_SEARCH_FZF" "$@" > "$NVIM_SEARCH_RESULT"', "nvim-search",
      "--read0", "--print0", "--delimiter=\t", "--with-nth=4", "--layout=reverse", "--border=none",
      "--multi", "--expect=ctrl-v,ctrl-x,ctrl-t,ctrl-q,esc" .. toggles, "--with-shell=/bin/sh -c",
      "--prompt=" .. titles[mode] .. "> ", "--print-query", "--query=" .. query,
      "--header=" .. entries.display(root) .. "\nEnter:open  ^V:vsplit  ^X:split  ^T:tab  ^Q:quickfix\nTab:select  Alt-a:all  Alt-d:clear  ^/:preview  Esc:cancel",
      '--preview=exec "$NVIM_SEARCH_NVIM" -l "$NVIM_SEARCH_WORKER" preview {1} {2}',
      "--preview-window=right,55%,border-left,<90(up,50%,border-bottom)",
      "--bind=ctrl-/:toggle-preview,alt-a:select-all,alt-d:deselect-all",
    }
    if mode == "grep" or mode == "literal" then
      args[#args + 1] = "--disabled"
      args[#args + 1] = '--bind=change:reload(sleep 0.12; exec "$NVIM_SEARCH_NVIM" -l "$NVIM_SEARCH_WORKER" "$NVIM_SEARCH_MODE" "$NVIM_SEARCH_ROOT" {q} "$NVIM_SEARCH_IGNORED")'
    elseif mode ~= "lines" then
      args[#args + 1] = "--scheme=path"
    end
    session.group = vim.api.nvim_create_augroup("SelfSearch", { clear = true })
    vim.api.nvim_create_autocmd("WinClosed", { group = session.group, callback = function(event)
      local win = tonumber(event.match)
      if win == session.win or win == session.origin then M.close() end
    end })
    vim.api.nvim_create_autocmd("BufWipeout", { group = session.group, buffer = session.buf, callback = M.close })
    vim.api.nvim_create_autocmd("VimLeavePre", { group = session.group, callback = M.close })
    vim.api.nvim_create_autocmd("VimResized", { group = session.group, callback = function()
      local resized = dimensions()
      if not resized then M.close(); return end
      vim.api.nvim_win_set_config(session.win, resized)
    end })
    session.job = vim.fn.jobstart(args, { term = true, cwd = root,
      env = {
        NVIM_SEARCH_NVIM = vim.v.progpath, NVIM_SEARCH_WORKER = worker, NVIM_SEARCH_ROOT = root,
        NVIM_SEARCH_MODE = mode, NVIM_SEARCH_QUERY = query, NVIM_SEARCH_IGNORED = opts.ignored and "1" or "0",
        NVIM_SEARCH_EXTENSION = opts.extension or "",
        NVIM_SEARCH_MODIFIED = (needs_rg or mode == "changed") and modified_paths(session) or "",
        NVIM_SEARCH_FZF = fzf, NVIM_SEARCH_RG = rg, NVIM_SEARCH_BAT = vim.fn.exepath("bat"),
        NVIM_SEARCH_INPUT = session.temp .. "/input", NVIM_SEARCH_LINES = session.temp .. "/lines",
        NVIM_SEARCH_RESULT = session.temp .. "/result", NVIM_LOG_FILE = session.temp .. "/worker.log",
        FZF_DEFAULT_COMMAND = source, FZF_DEFAULT_OPTS = "", FZF_DEFAULT_OPTS_FILE = "", SHELL = "/bin/sh",
      },
      on_exit = function(_, code) vim.schedule(function() finish(session, code) end) end,
    })
    if session.job <= 0 then error("Could not start fzf") end
    vim.cmd.startinsert()
  end)
  if not ok then cleanup(session); notify("Could not start search: " .. tostring(failure)) end
end

function M.files(opts) start("files", opts) end
function M.grep(opts) start("grep", opts) end
function M.literal(opts) start("literal", opts) end
function M.changed(opts) start("changed", opts) end
function M.pins() start("pins", { cwd = require("config.project").root() }) end
function M.jumps() start("jumps") end
function M.recent() start("recent") end
function M.buffers() start("buffers") end
function M.modified() start("modified") end
function M.lines() start("lines") end

function M.word(visual)
  local query
  if visual then
    query = table.concat(vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() }), "\n")
    vim.cmd.normal({ args = { "\27" }, bang = true })
  else
    query = vim.fn.expand("<cword>")
  end
  if query == "" then notify("No text to search."); return end
  M.literal({ query = query })
end

function M.resume()
  if not previous then notify("No previous search query."); return end
  start(previous.mode, previous)
end

return M
