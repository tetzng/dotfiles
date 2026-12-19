local directory = vim.fs.dirname(arg[0])
package.loaded["config.paths"] = dofile(directory .. "/../paths.lua")
local entries = dofile(directory .. "/entries.lua")
local uv = vim.uv
local MAX_BYTES = 8 * 1024 * 1024
local MAX_PREVIEW_BYTES = 2 * 1024 * 1024
io.stdout:setvbuf("no")

local function emit(record)
  io.stdout:write(record .. "\0")
end

local function preview(encoded, number)
  local path = entries.path(encoded)
  local line = tonumber(number)
  if not path or not line or line < 1 then return end
  if vim.env.NVIM_SEARCH_MODE == "lines" then path = vim.env.NVIM_SEARCH_LINES end
  if path == "" then io.write("No saved file to preview.\n"); return end
  if not require("config.paths").searchable(vim.env.NVIM_SEARCH_MODE, vim.env.NVIM_SEARCH_ROOT, path) then
    io.write("Preview unavailable.\n")
    return
  end
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    io.write("Could not read file.\n")
    return
  end
  if stat.size > MAX_PREVIEW_BYTES then
    io.write("Preview skipped: file exceeds 2 MiB. Press Enter to open.\n")
    return
  end
  local fd = uv.fs_open(path, "r", 0)
  if not fd then io.write("Could not read file.\n"); return end
  local data = uv.fs_read(fd, MAX_PREVIEW_BYTES, 0)
  uv.fs_close(fd)
  if not data then io.write("Could not read file.\n"); return end
  if data:find("%z") then io.write("Preview skipped: binary file.\n"); return end

  local height = tonumber(vim.env.FZF_PREVIEW_LINES) or 24
  local first = math.max(1, line - math.floor(height / 3))
  local last = first + 200 - 1
  local bat = vim.env.NVIM_SEARCH_BAT or vim.fn.exepath("bat")
  if bat ~= "" then
    local result = vim.system({ bat, "--no-config", "--color=always", "--paging=never", "--style=numbers",
      "--wrap=never", "--line-range=" .. first .. ":" .. last, "--highlight-line=" .. line,
      "--terminal-width=" .. (tonumber(vim.env.FZF_PREVIEW_COLUMNS) or 80), "--", path },
      { timeout = 3000 }):wait()
    if result.code == 0 then io.write(result.stdout); return end
  end
  local lines = vim.split(data, "\n", { plain = true })
  for i = first, math.min(last, #lines) do
    io.write(string.format("%s%6d %s\n", i == line and ">" or " ", i, entries.display(lines[i]:sub(1, 1000))))
  end
end

local function source(mode, root, query, ignored)
  local text_search = mode == "grep" or mode == "literal"
  if text_search and query == "" then return end
  local args
  if mode == "changed" then
    args = { "git", "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false",
      "status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=all" }
  else
    local rg = vim.env.NVIM_SEARCH_RG or vim.fn.exepath("rg")
    if rg == "" then emit(entries.message("rg not found.")); return end
    args = { rg, "--no-config", "--hidden", "--glob", "!**/.git", "--glob", "!**/.git/**", "--color=never" }
    local extension = vim.env.NVIM_SEARCH_EXTENSION
    if extension and extension ~= "" then
      vim.list_extend(args, { "--type-add", "readerscope:*." .. extension, "--type", "readerscope" })
    end
    if ignored == "1" then args[#args + 1] = "--no-ignore" end
    if mode == "files" then
      vim.list_extend(args, { "--files", "--null", "--", "." })
    else
      if mode == "literal" then args[#args + 1] = "--fixed-strings" end
      if query:find("\n", 1, true) then args[#args + 1] = "--multiline" end
      vim.list_extend(args, { "--json", "--smart-case", "--", query, "." })
    end
  end

  local version = text_search and entries.text_versions(query) or nil
  local modified, list = {}, vim.env.NVIM_SEARCH_MODIFIED
  if list and list ~= "" then
    for _, line in ipairs(vim.fn.readfile(list)) do modified[vim.base64.decode(line)] = true end
  end
  local separator = text_search and "\n" or "\0"
  local limit = text_search and 10000 or 20000
  local count, bytes, pending, stderr = 0, 0, "", ""
  local process, stopped
  local function stop(message)
    if stopped then return end
    stopped = true
    emit(entries.message(message))
    if process then process:kill("sigterm") end
  end
  local function candidate(path, line, col, label, matched_lines)
    if stopped then return end
    local absolute = vim.fs.normalize(vim.fs.joinpath(root, path), { expand_env = false })
    local tag = version and version(absolute)
    if tag == false then return end
    if modified[absolute] then label = "● " .. label end
    local record = entries.encode(absolute, line, col, label, tag, matched_lines)
    if count >= limit or bytes + #record + 1 > MAX_BYTES then
      stop("Result limit reached. Narrow your query or search directory.")
      return
    end
    count, bytes = count + 1, bytes + #record + 1
    emit(record)
  end
  local function decode_text(value)
    return value.text or vim.base64.decode(value.bytes)
  end
  local skip_original = false
  local function consume(record)
    if mode == "files" then
      candidate(record, 1, 1, (record:gsub("^%./", "")))
    elseif mode == "changed" then
      if skip_original then skip_original = false; return end
      local status, path = record:sub(1, 2), record:sub(4)
      skip_original = status:find("[RC]") ~= nil
      if status:find("D", 1, true) and status ~= "UD" and status ~= "DU" then return end
      local stat = uv.fs_stat(vim.fs.joinpath(root, path))
      if stat and stat.type == "file" then candidate(path, 1, 1, "[" .. status .. "] " .. path) end
    else
      local ok, event = pcall(vim.json.decode, record)
      if not ok then stop("Could not parse rg results."); return end
      if event.type ~= "match" then return end
      local match = event.data
      local path = decode_text(match.path)
      local line = match.line_number
      local col = match.submatches[1].start + 1
      local raw = decode_text(match.lines)
      local text = raw:gsub("\r\n", "\n"):gsub("\n$", "")
      local label = string.format("%s:%d:%d: %s", path:gsub("^%./", ""), line, col, text:sub(1, 1000))
      candidate(path, line, col, label, raw)
    end
  end
  process = vim.system(args, {
    cwd = root,
    env = { GIT_TERMINAL_PROMPT = "0", GIT_NO_LAZY_FETCH = "1" },
    timeout = 15000,
    stdout = function(err, chunk)
      if stopped then return end
      if err then stop("Could not read search results: " .. err); return end
      if not chunk then return end
      pending = pending .. chunk
      while not stopped do
        local ending = pending:find(separator, 1, true)
        if not ending then break end
        local record = pending:sub(1, ending - 1)
        pending = pending:sub(ending + 1)
        consume(record)
      end
      if #pending > 2 * 1024 * 1024 then stop("Search stopped: result line too large. Narrow your search.") end
    end,
    stderr = function(_, chunk)
      if chunk and #stderr < 4000 then stderr = (stderr .. chunk):sub(1, 4000) end
    end,
  })
  local result = process:wait()
  if stopped then return end
  if result.code == 124 then
    emit(entries.message("Search timed out after 15 seconds. Narrow your search directory."))
  elseif result.code > 1 then
    emit(entries.message("Search error: " .. (stderr ~= "" and stderr or tostring(result.code))))
  elseif mode == "changed" and count == 0 then
    emit(entries.message("No changed files to open."))
  end
end

local ok, err = pcall(function()
  if arg[1] == "preview" then
    preview(arg[2], arg[3])
  elseif arg[1] == "files" or arg[1] == "grep" or arg[1] == "literal" or arg[1] == "changed" then
    source(arg[1], arg[2], arg[3] or "", arg[4])
  else
    error("unknown search worker mode")
  end
end)
if not ok then
  if arg[1] == "preview" then io.write("Preview error: " .. entries.display(tostring(err)) .. "\n")
  else emit(entries.message("Search error: " .. tostring(err))) end
end
