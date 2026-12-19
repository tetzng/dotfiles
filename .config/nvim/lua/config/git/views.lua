local M = {}
local api = vim.api
local paths = require("config.paths")
local lines = require("config.git.lines")
local active

local function notify(message)
  vim.notify(message, vim.log.levels.INFO, { title = "Git" })
end

local function cancel()
  if active and active.job then pcall(active.job.kill, active.job, 9) end
  active = nil
end

api.nvim_create_autocmd("VimLeavePre", { callback = cancel })

local function current(ctx)
  return active == ctx and api.nvim_get_current_win() == ctx.win and api.nvim_get_current_buf() == ctx.buf
    and api.nvim_buf_get_name(ctx.buf) == ctx.name and api.nvim_buf_get_changedtick(ctx.buf) == ctx.tick
    and api.nvim_win_get_cursor(ctx.win)[1] == ctx.row
end

local function read(ctx, args, failure, callback)
  local argv = ctx.jj and { "jj", "--no-pager", "--color", "never", "--no-integrate-operation", "--ignore-working-copy" } or { "git", "--no-pager", "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false",
    "-c", "diff.autoRefreshIndex=false", "-c", "log.showSignature=false", "-C", ctx.dir }
  vim.list_extend(argv, args)
  local chunks, size, problem = {}, 0, nil
  vim.uv.update_time()
  local ok, job = pcall(vim.system, argv, {
    cwd = ctx.jj and ctx.dir or nil,
    timeout = 2500,
    stderr = false,
    env = { GIT_TERMINAL_PROMPT = "0", GIT_NO_LAZY_FETCH = "1", GIT_NO_REPLACE_OBJECTS = "1", GIT_ALLOW_PROTOCOL = "" },
    stdout = function(err, data)
      if err then problem = failure end
      if problem or not data then return end
      size = size + #data
      if size > lines.max_bytes then
        problem = ctx.jj and "jj output too large" or "Git output too large"
        if ctx.job then pcall(ctx.job.kill, ctx.job, 9) end
      else chunks[#chunks + 1] = data end
    end,
  }, vim.schedule_wrap(function(result)
    ctx.job = nil
    if not current(ctx) then return end
    if problem then notify(problem)
    elseif result.code == 124 then notify(ctx.jj and "jj timed out" or "Git timed out")
    elseif result.code ~= 0 or result.signal ~= 0 then notify(failure)
    else callback(table.concat(chunks)) end
  end))
  if not ok then notify(ctx.jj and "jj unavailable" or "Git unavailable"); return end
  ctx.job = job
end

local function with_file(action, allow_missing_index)
  cancel()
  local name = api.nvim_buf_get_name(0)
  if vim.bo.buftype ~= "" or name == "" then notify("Not a file"); return end
  if vim.fn.executable("git") ~= 1 then notify("Git unavailable"); return end
  local dir = vim.uv.fs_realpath(vim.fs.dirname(name))
  if not dir then notify("Directory unavailable"); return end
  local file = dir .. "/" .. vim.fs.basename(name)
  local stat = vim.uv.fs_lstat(file)
  if stat and stat.type ~= "file" then notify("Not a regular file"); return end
  local ctx = { name = name, dir = dir, win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf(),
    row = api.nvim_win_get_cursor(0)[1], tick = api.nvim_buf_get_changedtick(0) }
  active = ctx
  read(ctx, { "rev-parse", "--show-toplevel" }, "Not a Git repository", function(output)
    ctx.dir = output:gsub("\n$", "")
    if file:sub(1, #ctx.dir + 1) ~= ctx.dir .. "/" then notify("Path outside repository"); return end
    ctx.path = file:sub(#ctx.dir + 2)
    read(ctx, { "ls-files", "--stage", "-z", "--", ctx.path }, "Index unavailable", function(index)
      if index == "" then
        if not allow_missing_index then notify("Untracked file"); return end
      elseif not index:match("^100%d%d%d %x+ 0\t") then notify("Not a regular tracked file"); return end
      action(ctx)
    end)
  end)
end

local function show(title, text, filetype)
  if text:find("\0", 1, true) then notify("Binary content"); return end
  local _, count = text:gsub("\n", "")
  if text ~= "" and text:sub(-1) ~= "\n" then count = count + 1 end
  if count > lines.max_lines then notify("Git output too large"); return end
  local content = vim.split(text:gsub("\n$", ""), "\n", { plain = true })
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, true, content)
  vim.bo[buf].bufhidden, vim.bo[buf].modifiable, vim.bo[buf].readonly = "wipe", false, true
  vim.bo[buf].filetype = filetype
  local width, height = math.max(1, math.floor(vim.o.columns * 0.88)), math.max(1, math.floor(vim.o.lines * 0.75))
  local win = api.nvim_open_win(buf, true, { relative = "editor", width = width, height = height,
    row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)), col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    style = "minimal", border = "rounded", title = " " .. title .. " ", title_pos = "center" })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function() api.nvim_win_close(win, true) end, { buffer = buf, desc = "Close Git view" })
  end
end

local function resolve(ctx, ref, callback)
  read(ctx, { "rev-parse", "--verify", "--end-of-options", ref .. "^{commit}" }, "Git revision unavailable", function(output)
    local oid = output:match("^(%x+)\n$")
    if oid then callback(oid) else notify("Git revision unavailable") end
  end)
end

local function diff(ctx, title, revision)
  local args = {
    "-c", "filter.unset.clean=", "-c", "filter.unset.process=",
    "-c", "filter.unspecified.clean=", "-c", "filter.unspecified.process=",
    "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=all",
  }
  if revision then args[#args + 1] = revision end
  vim.list_extend(args, { "--", ctx.path })
  read(ctx, args, "Diff unavailable", function(output)
    if output == "" then notify("No changes for this file") else show(title, output, "diff") end
  end)
end

function M.diff(ref)
  with_file(function(ctx)
    read(ctx, { "check-attr", "-z", "filter", "working-tree-encoding", "--", ctx.path },
      "Git attributes unavailable", function(attributes)
        local reason = lines.conversion_reason(attributes, ctx.path)
        if reason then notify(reason); return end
        if ref == "" then diff(ctx, "Unstaged changes")
        else resolve(ctx, ref, function(oid) diff(ctx, "Changes since " .. oid:sub(1, 12), oid) end) end
      end)
  end)
end

function M.staged()
  with_file(function(ctx) diff(ctx, "Staged changes", "--cached") end, true)
end

local function versions(output)
  local fields, items, i = vim.split(output, "\0", { plain = true }), {}, 1
  while i < #fields do
    local commit, subject = fields[i]:match("^(%x+) (.*)$")
    local mode, blob, kind = fields[i + 1]:match("^\n:%d+ (%d+) %x+ (%x+) (%u)")
    if not commit or not blob then break end
    if mode == "100644" or mode == "100755" then
      local label = commit:sub(1, 12) .. " " .. vim.fn.strcharpart(paths.display(subject), 0, 160)
      items[#items + 1] = { commit = commit, blob = blob, label = label }
    end
    i = i + ((kind == "R" or kind == "C") and 4 or 3)
  end
  return items
end

function M.history()
  with_file(function(ctx)
    read(ctx, { "log", "--follow", "--find-renames", "--max-count=100", "--no-ext-diff", "--no-textconv", "--no-color",
      "--raw", "--no-abbrev", "--format=%H %as %s", "-z", "--", ctx.path }, "History unavailable", function(output)
      local items = versions(output)
      if #items == 0 then notify("No file history"); return end
      vim.ui.select(items, { prompt = "File history", format_item = function(item) return item.label end }, function(item)
        if not item or not current(ctx) then return end
        read(ctx, { "cat-file", "blob", item.blob }, "Historical file unavailable", function(blob)
          show("File at " .. item.commit:sub(1, 12), blob, vim.bo[ctx.buf].filetype)
        end)
      end)
    end)
  end)
end

local function with_head_range(ctx, first, last, action)
  if vim.bo[ctx.buf].modified then notify("Unsaved changes"); return end
  local encoding = vim.bo[ctx.buf].fileencoding
  if vim.bo[ctx.buf].binary or vim.bo[ctx.buf].fileformat == "mac" or (encoding ~= "" and encoding ~= "utf-8") then
    notify("Unsupported file format"); return
  end
  local text, reason = lines.contents(ctx.buf)
  if not text then notify(reason); return end
  resolve(ctx, "HEAD", function(commit)
    read(ctx, { "ls-tree", "-z", commit, "--", ctx.path }, "HEAD unavailable", function(tree)
      local oid = tree:match("^100%d%d%d blob (%x+)\t")
      if not oid then notify("Not a regular file in HEAD"); return end
      read(ctx, { "cat-file", "blob", oid }, "HEAD file unavailable", function(blob)
        local row, why = lines.head_range(blob, text, ctx.buf, first, last)
        if not row then notify(why); return end
        action(commit, row)
      end)
    end)
  end)
end

function M.blame()
  with_file(function(ctx)
    with_head_range(ctx, ctx.row, ctx.row, function(commit, row)
      read(ctx, { "blame", "--line-porcelain", "--no-textconv", "-L", row .. "," .. row, commit, "--", ctx.path },
        "Blame unavailable", function(output)
          local oid = output:match("^(%x+) ")
          if not oid or oid:match("^0+$") then notify("Uncommitted line"); return end
          read(ctx, { "show", "--no-patch", "--no-notes", "--no-color",
            "--format=commit %H%nAuthor: %an <%ae>%nDate: %aI%n%n%B", oid, "--" },
            "Commit unavailable", function(message) show("Blame commit", message, "git") end)
        end)
    end)
  end)
end

local function github_repository(remote)
  remote = remote:gsub("\n$", "")
  if remote:find("[%c%s?#\\]") then return end
  local host, path = remote:match("^git@([^:]+):(.+)$")
  if not host then
    local scheme, authority, rest = remote:match("^(%a+)://([^/]+)/(.+)$")
    if scheme ~= "https" and scheme ~= "ssh" then return end
    host = authority:gsub("^[^@]+@", ""):gsub(scheme == "ssh" and ":22$" or ":443$", "")
    path = rest
  end
  if host:lower() ~= "github.com" then return end
  path = path:gsub("/$", ""):gsub("%.git$", "")
  local owner, repo = path:match("^([%w%-]+)/([%w._%-]+)$")
  if owner and repo ~= "." and repo ~= ".." then return owner .. "/" .. repo end
end

function M.permalink(first, last, register)
  with_file(function(ctx)
    with_head_range(ctx, first, last, function(commit, row)
      read(ctx, { "config", "--get", "remote.origin.url" }, "Git origin unavailable", function(remote)
        local repository = github_repository(remote)
        if not repository then notify("GitHub origin unavailable"); return end
        local path = ctx.path:gsub("[^%w._~/%-]", function(char) return ("%%%02X"):format(char:byte()) end)
        local anchor = "#L" .. row .. (last > first and "-L" .. (row + last - first) or "")
        local url = "https://github.com/" .. repository .. "/blob/" .. commit .. "/" .. path .. anchor
        local ok, result = pcall(vim.fn.setreg, register, url, "v")
        notify(ok and result == 0 and "Copied GitHub permalink" or "Could not copy GitHub permalink")
      end)
    end)
  end)
end

function M.jj(operations)
  cancel()
  if vim.fn.executable("jj") ~= 1 then notify("jj unavailable"); return end
  local name = api.nvim_buf_get_name(0)
  local dir = vim.bo.buftype == "" and name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  local root = vim.uv.fs_realpath(dir)
  while root and not vim.uv.fs_stat(root .. "/.jj") do
    local parent = vim.fs.dirname(root)
    if parent == root then root = nil; break end
    root = parent
  end
  if not root then notify("Not in a jj workspace"); return end
  local ctx = { name = name, dir = root, win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf(),
    row = api.nvim_win_get_cursor(0)[1], tick = api.nvim_buf_get_changedtick(0), jj = true }
  active = ctx
  local args = operations and { "op", "log" } or { "log", "-r", "ancestors(@, 100)" }
  local template = operations and [[id ++ " " ++ id.short(12) ++ " " ++ description.first_line() ++ "\n"]]
    or [[commit_id ++ " " ++ change_id.short(8) ++ " " ++ bookmarks ++ " " ++ description.first_line() ++ "\n"]]
  vim.list_extend(args, { "--limit", "100", "--no-graph", "-T", template })
  read(ctx, args, "jj history unavailable", function(output)
    local items = {}
    for line in output:gmatch("[^\n]+") do
      local id, label = line:match("^(%x+) (.+)$")
      if id and (#id == (operations and 128 or 40)) then
        items[#items + 1] = { id = id, label = vim.fn.strcharpart(paths.display(label), 0, 160) }
      end
    end
    if #items == 0 then notify("No jj history"); return end
    vim.ui.select(items, { prompt = operations and "jj operations" or "jj changes",
      format_item = function(item) return item.label end }, function(item)
      if not item or not current(ctx) then return end
      local command = operations and { "op", "show", item.id } or { "show", "--git", item.id }
      read(ctx, command, "jj details unavailable", function(text)
        show(operations and "jj operation" or "jj change", text, "diff")
      end)
    end)
  end)
end

return M
