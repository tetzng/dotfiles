-- Real Git history, isolated files and an attached UI exercise current-line blame.
local passed, failures = 0, 0
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/blame"
local root = base .. "/repo '$HOME 日本語"
local filename = "odd % '$HOME :\tline\nname.txt"
local file = root .. "/" .. filename
local function write(path, bytes)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local handle = assert(io.open(path, "wb")); handle:write(bytes); handle:close()
end
local function read(path)
  local handle = assert(io.open(path, "rb")); local bytes = handle:read("*a"); handle:close(); return bytes
end
local function git(cwd, ...)
  local argv = { "git", "--no-optional-locks", "--literal-pathspecs", "-C", cwd }
  vim.list_extend(argv, { ... })
  local result = vim.system(argv, { text = true, env = {
    GIT_COMMITTER_DATE = "2020-01-02T12:00:00+0000", GIT_AUTHOR_DATE = "2020-01-02T12:00:00+0000",
  } }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
vim.fn.mkdir(root, "p")
git(root, "init", "-b", "main")
git(root, "config", "user.name", "Reader Alice")
git(root, "config", "user.email", "reader@example.invalid")
write(file, "first\nsecond\nthird\n")
write(root .. "/other.txt", "another file\n")
git(root, "add", "--", file, "other.txt")
git(root, "commit", "-m", "Initial reader fixture")
local first_commit = vim.trim(git(root, "rev-parse", "HEAD"))
write(file, "first\nchanged second\nthird\n")
git(root, "add", "--", file)
git(root, "commit", "--author=Reader Bob <bob@example.invalid>", "-m", "Second %{execute('let g:blame_injected=1')}\t\27label")
local second_commit = vim.trim(git(root, "rev-parse", "HEAD"))
local ok, blame = pcall(require, "config.blame")
local function test(name, fn)
  local success, err = pcall(fn)
  if success then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end
local function wait_for(fn, message)
  assert(vim.wait(7000, fn, 10), (message or "Blame state did not update") .. ": " .. vim.inspect(blame.status()))
end
local function edit(path, row)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf); vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { row or 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  return buf
end
local function author(name, row)
  wait_for(function()
    local s = blame.status()
    return s.author == name and s.line == row and not s.reason
  end, "Expected " .. name .. " on line " .. row)
  return blame.status()
end
local function reason(expected)
  wait_for(function() return blame.status().reason == expected end, "Expected " .. expected)
  assert(not blame.status().text, "suppressed blame retained visible text")
end

local function shell_quote(value) return "'" .. value:gsub("'", "'\\''") .. "'" end
local function only_blame(fn)
  local signs, prior = require("config.git"), require("config.git").status()
  signs.setup({ enabled = false })
  local success, err = pcall(fn)
  edit(file, 2)
  local restore = prior.options; restore.enabled = prior.enabled
  signs.setup(restore)
  if not success then error(err) end
end

local function repository(directory, name, bytes)
  vim.fn.mkdir(directory, "p")
  git(directory, "init", "-b", "main")
  git(directory, "config", "user.name", "Reader Alice")
  git(directory, "config", "user.email", "reader@example.invalid")
  write(directory .. "/" .. name, bytes)
  git(directory, "add", "--", name)
  git(directory, "commit", "-m", "Initial reader fixture")
end

-- Delay real Git, retaining TERM cleanup for the wrapper and its owned sleep.
-- This exercises subprocess cancellation and timeout without fabricated output.
local slow_counter = 0
local function slow_git(delay, fn)
  slow_counter = slow_counter + 1
  local directory = base .. "/slow-git-" .. slow_counter
  local log = directory .. "/pids"
  local real_git, original_path = vim.fn.exepath("git"), vim.env.PATH
  local function quote(value) return "'" .. value:gsub("'", "'\\''") .. "'" end
  write(directory .. "/git", table.concat({ "#!/bin/sh", "for argument do",
    "  if test \"$argument\" = blame; then",
    "    sleeper=''",
    "    trap 'if test -n \"$sleeper\"; then kill \"$sleeper\" 2>/dev/null || :; wait \"$sleeper\" 2>/dev/null || :; fi; exit 143' TERM INT",
    "    /bin/sleep " .. tostring(delay) .. " &", "    sleeper=$!",
    "    printf '%s\\n' \"$$\" \"$sleeper\" >> " .. quote(log),
    "    wait \"$sleeper\"", "    trap - TERM INT", "    break", "  fi", "done",
    "exec " .. quote(real_git) .. " \"$@\"", "",
  }, "\n"))
  assert(vim.uv.fs_chmod(directory .. "/git", 493))
  vim.env.PATH = directory .. ":" .. original_path
  local function entered(minimum)
    return vim.uv.fs_stat(log) and #vim.fn.readfile(log) >= (minimum or 2)
  end
  local success, err = pcall(fn, entered)
  blame.setup({ enabled = false, delay_ms = 100 })
  vim.env.PATH = original_path
  local cleaned = vim.wait(2000, function()
    if not vim.uv.fs_stat(log) then return true end
    for _, pid in ipairs(vim.fn.readfile(log)) do
      if vim.uv.kill(tonumber(pid), 0) then return false end
    end
    return true
  end, 10)
  blame.setup({ enabled = true, delay_ms = 100 })
  assert(cleaned, "delayed Git fixture left a live wrapper or sleep process")
  if not success then error(err) end
end

test("blame module provides optional current-line attribution", function()
  assert(ok, "Current-line blame module is missing")
  assert(type(blame.setup) == "function" and type(blame.status) == "function")
end)
if not ok then vim.cmd("cquit 1"); return end

test("disabled setup can be toggled on without mutating options", function()
  local opts = { enabled = false, delay_ms = 100 }
  blame.setup(opts)
  assert(vim.fn.exists(":GitBlameToggle") == 2)
  edit(file); reason("Disabled")
  vim.cmd.GitBlameToggle()
  local s = author("Reader Alice", 1)
  assert(s.enabled and s.commit == first_commit and s.date == "2020-01-02")
  assert(opts.enabled == false and opts.delay_ms == 100, "runtime toggle mutated caller options")
end)

test("literal tracked filenames show the current line's author date and summary", function()
  vim.g.blame_injected = 0
  edit(file, 2)
  local s = author("Reader Bob", 2)
  assert(s.commit == second_commit and s.date == "2020-01-02")
  assert(s.text:find("Reader Bob", 1, true) and s.text:find("2020-01-02", 1, true))
  assert(s.text:find("Second %{execute", 1, true) and s.text:find("\\t\\x1blabel", 1, true), s.text)
  assert(not s.text:find("[%z\1-\31\127]"), "commit controls escaped sanitization")
  assert(vim.g.blame_injected == 0, "commit metadata executed code")
end)

test("status snapshots cannot mutate active options or attribution", function()
  local snapshot = blame.status()
  snapshot.enabled, snapshot.author, snapshot.options.delay_ms = false, "Changed", 5000
  local current = blame.status()
  assert(current.enabled and current.author == "Reader Bob" and current.options.delay_ms == 100)
end)

test("repeated setup preserves a session toggle and does not duplicate callbacks", function()
  vim.cmd.GitBlameToggle(); reason("Disabled")
  local count = #vim.api.nvim_get_autocmds({ group = "ReaderGitBlame" })
  blame.setup(); blame.setup()
  assert(not blame.status().enabled, "no-argument setup reset the session toggle")
  assert(#vim.api.nvim_get_autocmds({ group = "ReaderGitBlame" }) == count)
  blame.setup({ enabled = true, delay_ms = 100 })
  assert(#vim.api.nvim_get_autocmds({ group = "ReaderGitBlame" }) == count)
  author("Reader Bob", 2)
end)

test("invalid setup cannot partially disable a working blame session", function()
  local success = pcall(blame.setup, { enabled = false, delay_ms = 0 })
  assert(not success and blame.status().enabled)
  author("Reader Bob", 2)
end)

test("unsaved edits immediately suppress stale authors until the buffer is reloaded", function()
  local buf = edit(file, 1); author("Reader Alice", 1)
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "unsaved changed line" })
  reason("Unsaved changes")
  vim.wait(250, function() return false end, 10)
  assert(not blame.status().author and not blame.status().text)
  assert(read(file) == "first\nchanged second\nthird\n" and vim.bo[buf].modified)
  vim.cmd.edit({ bang = true }); author("Reader Alice", 1)
end)

test("saved but uncommitted lines never claim an old author", function()
  local buf = edit(file, 1)
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "saved new line" })
  vim.cmd.write()
  reason("Uncommitted line")
  vim.api.nvim_win_set_cursor(0, { 2, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  author("Reader Bob", 2)
  write(file, "first\nchanged second\nthird\n"); vim.cmd.edit({ bang = true })
end)

test("external disk edits cannot change attribution for unchanged visible buffer text", function()
  edit(file, 1); author("Reader Alice", 1)
  write(file, "different disk line\nchanged second\nthird\n")
  vim.api.nvim_exec_autocmds("FocusGained", {})
  author("Reader Alice", 1)
  assert(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == "first")
  write(file, "first\nchanged second\nthird\n")
end)

test("rapid cursor movement and buffer switches discard earlier attribution", function()
  edit(file, 2)
  for i = 1, 12 do
    vim.api.nvim_win_set_cursor(0, { i % 3 + 1, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  end
  edit(root .. "/other.txt", 1)
  local s = author("Reader Alice", 1)
  assert(s.buffer == vim.api.nvim_get_current_buf() and s.summary == "Initial reader fixture")
  vim.wait(350, function() return false end, 10)
  assert(blame.status().summary == "Initial reader fixture")
end)

test("toggle cancellation does not allow a delayed result to restore blame", function()
  edit(file, 2)
  vim.cmd.GitBlameToggle(); reason("Disabled")
  vim.wait(450, function() return false end, 10)
  assert(blame.status().reason == "Disabled" and not blame.status().text)
  vim.cmd.GitBlameToggle(); author("Reader Bob", 2)
end)

test("in-flight Git results cannot repopulate switched or edited buffers", function()
  slow_git(0.45, function(entered)
    edit(file, 2)
    assert(vim.wait(3000, function() return entered() end, 5), "blame subprocess never started")
    edit(root .. "/other.txt", 1); author("Reader Alice", 1)
    local buf = edit(file, 2)
    assert(vim.wait(3000, function() return entered(6) end, 5), "second blame subprocess never started")
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "changed while Git was running" })
    reason("Unsaved changes")
    vim.wait(650, function() return false end, 10)
    assert(blame.status().reason == "Unsaved changes" and not blame.status().author)
    vim.cmd.edit({ bang = true })
  end)
  author("Reader Bob", 2)
end)

test("slow Git is bounded and leaves no active subprocess", function()
  slow_git(3, function(entered)
    local started = vim.uv.hrtime()
    edit(file, 2)
    assert(vim.wait(3000, function() return entered() end, 5), "slow blame subprocess never started")
    reason("Git timed out")
    assert((vim.uv.hrtime() - started) / 1e6 < 4000, "Git exceeded its time bound")
    assert(not blame.status().pending)
  end)
end)

test("untracked nonrepository and unnamed buffers clear previous attribution", function()
  local untracked = root .. "/untracked.txt"; write(untracked, "new\n")
  edit(untracked); reason("Untracked file")
  local outside = base .. "/outside.txt"; write(outside, "outside\n")
  edit(outside); reason("Not a Git repository")
  vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false)); reason("Not a file")
end)

test("binary and unsupported encodings have explicit suppression reasons", function()
  local binary = root .. "/binary.dat"; write(binary, "first\0binary\n")
  local encoded = root .. "/encoded.txt"; write(encoded, assert(vim.iconv("日本語\n", "utf-8", "euc-jp")))
  git(root, "add", "--", binary, encoded); git(root, "commit", "-m", "Binary and encoded fixtures")
  edit(binary); reason("Binary content")
  edit(encoded); reason("Unsupported encoding")
end)

test("UTF-8 BOM and DOS bytes keep correct committed attribution", function()
  local path = root .. "/bom-dos.txt"; write(path, "\239\187\191first\r\nsecond\r\n")
  git(root, "add", "--", path); git(root, "commit", "-m", "BOM and DOS fixture")
  edit(path, 2)
  assert(vim.bo.bomb and vim.bo.fileformat == "dos")
  assert(author("Reader Alice", 2).summary == "BOM and DOS fixture")
end)

for _, kind in ipairs({ "clean", "process" }) do
  test("blame does not execute configured " .. kind .. " filters", function()
    only_blame(function()
      local directory = base .. "/filter-" .. kind
      local marker, script = directory .. "/filter-ran", directory .. "/filter.sh"
      repository(directory, filename, "first\nsecond\n")
      write(script, "#!/bin/sh\n: > " .. shell_quote(marker) .. "\n" .. (kind == "clean" and "/bin/cat\n" or "exit 1\n"))
      assert(vim.uv.fs_chmod(script, 493))
      git(directory, "config", "filter.reader." .. kind, shell_quote(script))
      git(directory, "config", "filter.reader.required", "true")
      -- A wildcard also covers the tab and newline in this literal filename.
      write(directory .. "/.gitattributes", "*.txt filter=reader\n")
      local index, config = read(directory .. "/.git/index"), read(directory .. "/.git/config")
      local buf = edit(directory .. "/" .. filename, 2)
      wait_for(function() local s = blame.status(); return s.buffer == buf and not s.pending end)
      assert(not vim.uv.fs_stat(marker), "blame executed the configured " .. kind .. " filter")
      reason("Git filter configured")
      assert(read(directory .. "/.git/index") == index and read(directory .. "/.git/config") == config)
    end)
  end)
end

test("attributes changed after inspection still cannot execute a filter", function()
  only_blame(function()
    local directory = base .. "/filter-race"
    local marker, script = directory .. "/filter-ran", directory .. "/filter.sh"
    repository(directory, filename, "first\nsecond\n")
    write(script, "#!/bin/sh\n: > " .. shell_quote(marker) .. "\n/bin/cat\n")
    assert(vim.uv.fs_chmod(script, 493))
    git(directory, "config", "filter.reader.clean", shell_quote(script))
    local real_git, original_path = vim.fn.exepath("git"), vim.env.PATH
    local wrapper = directory .. "/bin/git"
    write(wrapper, table.concat({ "#!/bin/sh", "for argument do", "  if test \"$argument\" = blame; then",
      "    printf '*.txt filter=reader\\n' > " .. shell_quote(directory .. "/.gitattributes"),
      "    break", "  fi", "done", "exec " .. shell_quote(real_git) .. " \"$@\"", "",
    }, "\n"))
    assert(vim.uv.fs_chmod(wrapper, 493))
    vim.env.PATH = directory .. "/bin:" .. original_path
    local success, err = pcall(function()
      edit(directory .. "/" .. filename, 2); author("Reader Alice", 2)
      assert(vim.uv.fs_stat(directory .. "/.gitattributes"), "attribute race fixture did not run")
      assert(not vim.uv.fs_stat(marker), "late attributes executed a filter")
    end)
    vim.env.PATH = original_path
    if not success then error(err) end
  end)
end)

test("blame disables repository fsmonitor hooks for every Git read", function()
  only_blame(function()
    local directory = base .. "/fsmonitor"
    local marker, script = directory .. "/fsmonitor-ran", directory .. "/monitor.sh"
    repository(directory, "tracked.txt", "first\nsecond\n")
    write(script, "#!/bin/sh\n: > " .. shell_quote(marker) .. "\nprintf 'reader-token\\0'\n")
    assert(vim.uv.fs_chmod(script, 493))
    git(directory, "config", "core.fsmonitor", script)
    git(directory, "config", "core.fsmonitorHookVersion", "2")
    local index, config = read(directory .. "/.git/index"), read(directory .. "/.git/config")
    edit(directory .. "/tracked.txt", 2); author("Reader Alice", 2)
    assert(not vim.uv.fs_stat(marker), "blame invoked the repository's fsmonitor hook")
    assert(read(directory .. "/.git/index") == index and read(directory .. "/.git/config") == config)
  end)
end)

test("normalized CRLF and BOM files keep their committed line attribution", function()
  local directory = base .. "/normalized-crlf"
  repository(directory, "tracked.txt", "first\nsecond\n")
  write(directory .. "/.gitattributes", "*.txt text eol=crlf\n")
  write(directory .. "/tracked.txt", "\239\187\191first\r\nsecond\r\n")
  git(directory, "add", "--", ".gitattributes", "tracked.txt")
  git(directory, "commit", "-m", "Normalized BOM and CRLF fixture")
  edit(directory .. "/tracked.txt", 2)
  assert(vim.bo.bomb and vim.bo.fileformat == "dos")
  assert(author("Reader Alice", 2).summary == "Initial reader fixture")
end)

test("line mapping preserves unique lines around staged additions and deletions", function()
  local directory = base .. "/line-mapping"
  repository(directory, "tracked.txt", "top\nrepeat\nunique middle\nold Bob line\nbottom\n")
  write(directory .. "/tracked.txt", "top\nrepeat\nunique middle\nrepeat\nbottom\n")
  git(directory, "add", "--", "tracked.txt")
  git(directory, "commit", "--author=Reader Bob <bob@example.invalid>", "-m", "Bob repeat")
  edit(directory .. "/tracked.txt", 4); author("Reader Bob", 4)
  write(directory .. "/tracked.txt", "added\ntop\nrepeat\nunique middle\nrepeat\nbottom\n")
  git(directory, "add", "--", "tracked.txt")
  vim.cmd.edit({ bang = true })
  vim.api.nvim_win_set_cursor(0, { 6, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  author("Reader Alice", 6)
  vim.api.nvim_win_set_cursor(0, { 1, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  reason("Uncommitted line")
  vim.api.nvim_win_set_cursor(0, { 5, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  reason("Ambiguous line")
  write(directory .. "/tracked.txt", "top\nunique middle\nrepeat\nbottom\n")
  git(directory, "add", "--", "tracked.txt")
  vim.cmd.edit({ bang = true })
  vim.api.nvim_win_set_cursor(0, { 2, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  author("Reader Alice", 2)
  vim.api.nvim_win_set_cursor(0, { 3, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", {})
  reason("Ambiguous line")
end)

test("symbolic links do not attribute their target's content", function()
  local link = root .. "/linked.txt"
  assert(vim.uv.fs_symlink(file, link))
  git(root, "add", "--", link); git(root, "commit", "-m", "Symlink fixture")
  -- bufadd reuses an already-open target inode; open the link independently.
  local existing = vim.fn.bufnr(file)
  if existing > 0 then vim.api.nvim_buf_delete(existing, { force = true }) end
  local buf = edit(link); reason("Symbolic link")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("linked worktrees resolve current-line history using their own Git directory", function()
  local tree = base .. "/linked worktree"
  git(root, "worktree", "add", "-b", "reader/blame", tree, "HEAD")
  edit(tree .. "/" .. filename, 2)
  assert(author("Reader Bob", 2).commit == second_commit)
end)

test("large buffers are suppressed before running expensive history inspection", function()
  local path = root .. "/large.txt"; write(path, string.rep("a", 1024 * 1024 + 1) .. "\n")
  edit(path); reason("Buffer too large")
end)

test("HEAD content larger than the metadata cap is still inspected within the file bound", function()
  local directory = base .. "/head-medium"
  repository(directory, "tracked.txt", string.rep("a", 80 * 1024) .. "\nshort selected line\n")
  edit(directory .. "/tracked.txt", 2); author("Reader Alice", 2)
end)

for _, large in ipairs({
  { name = "bytes", text = string.rep("a", 1024 * 1024 + 1) .. "\n" },
  { name = "lines", text = string.rep("line\n", 20001) },
}) do
  test("HEAD " .. large.name .. " limit applies even when the visible buffer is small", function()
    local directory = base .. "/head-large-" .. large.name
    repository(directory, "tracked.txt", large.text)
    write(directory .. "/tracked.txt", "small replacement\n")
    edit(directory .. "/tracked.txt"); reason("HEAD file too large")
    assert(not blame.status().pending and not blame.status().author)
  end)
end

test("oversized real Git metadata is stopped without displaying partial attribution", function()
  local path, message = root .. "/long-summary.txt", base .. "/long-message.txt"
  write(path, "bounded metadata\n"); write(message, string.rep("metadata", 12000) .. "\n")
  git(root, "add", "--", path); git(root, "commit", "-F", message)
  edit(path); reason("Git output too large")
  assert(not blame.status().pending and not blame.status().author)
end)

test("read-only blame preserves index HEAD config and file bytes", function()
  local paths = { root .. "/.git/index", root .. "/.git/HEAD", root .. "/.git/config", file }
  local before = {}; for _, path in ipairs(paths) do before[path] = read(path) end
  edit(file, 2); author("Reader Bob", 2)
  for _ = 1, 3 do vim.api.nvim_exec_autocmds("FocusGained", {}); author("Reader Bob", 2) end
  for _, path in ipairs(paths) do assert(read(path) == before[path], "Blame changed " .. path) end
  assert(not vim.uv.fs_stat(root .. "/.git/index.lock"), "Git index lock was left behind")
end)

test("partial clones do not fetch or write missing objects during blame", function()
  local origin, partial = base .. "/promisor-origin.git", base .. "/partial-clone"
  git(base, "clone", "--bare", "--no-hardlinks", root, origin)
  git(origin, "config", "uploadpack.allowFilter", "true")
  git(base, "clone", "--filter=blob:none", "--no-checkout", "file://" .. origin, partial)
  git(partial, "read-tree", "HEAD")
  write(partial .. "/" .. filename, read(file))
  assert(git(partial, "rev-list", "--objects", "--missing=print", "HEAD"):find("\n?", 1, true), "partial clone has no missing objects")
  local signs = require("config.git")
  local prior = signs.status()
  signs.setup({ enabled = false })
  local before = git(partial, "count-objects", "-v")
  local success, err = pcall(function()
    edit(partial .. "/" .. filename, 2); reason("Blame unavailable")
    assert(git(partial, "count-objects", "-v") == before, "blame fetched missing objects")
  end)
  edit(file, 2)
  local restore = prior.options; restore.enabled = prior.enabled
  signs.setup(restore)
  if not success then error(err) end
end)

test("theme changes refresh the muted blame highlight", function()
  local dark
  for _, background in ipairs({ "dark", "light" }) do
    vim.o.background = background; vim.cmd.colorscheme("catppuccin")
    local color = vim.api.nvim_get_hl(0, { name = "ReaderGitBlame", link = false })
    assert(color.fg and not color.bg, "blame highlight needs a foreground only")
    assert(color.fg == tonumber(require("config.theme").palette().overlay1:sub(2), 16))
    if dark then assert(color.fg ~= dark, "blame color did not follow background") end
    dark = color.fg
  end
  vim.o.background = "dark"
end)

test("attached UI limits blame to the current split and hides it during edits", function()
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE" }, { rpc = true })
  assert(child > 0, "could not start attached Neovim")
  local pid = vim.fn.jobpid(child)
  local timeout = vim.defer_fn(function() pcall(vim.uv.kill, pid, 9) end, 20000)
  local function lua(code, ...) return vim.rpcrequest(child, "nvim_exec_lua", code, { ... }) end
  local function input(keys) vim.rpcrequest(child, "nvim_input", keys) end
  local function await(code, message)
    assert(vim.wait(5000, function() return lua(code) == true end, 10), message)
  end
  local function screen()
    return lua([[local lines={} for r=1,vim.o.lines do local line={} for c=1,vim.o.columns do line[#line+1]=vim.fn.screenstring(r,c) end lines[#lines+1]=table.concat(line) end return table.concat(lines,'\n')]])
  end
  local function count(text, needle)
    local _, n = text:gsub(needle, ""); return n
  end
  local success, err = pcall(function()
    vim.rpcrequest(child, "nvim_ui_attach", 180, 35, { rgb = true })
    await("return vim.v.vim_did_enter==1", "child startup did not finish")
    lua("require('config.blame').setup({enabled=true,delay_ms=100}); local b=vim.fn.bufadd(...);vim.fn.bufload(b);vim.api.nvim_set_current_buf(b);vim.cmd.vsplit();vim.api.nvim_win_set_cursor(0,{2,0})", file)
    await("return require('config.blame').status().author=='Reader Bob'", "current split did not receive blame")
    assert(vim.wait(1500, function() return count(screen(), "Reader Bob") == 1 end, 10), "blame did not render")
    local shown = screen()
    assert(count(shown, "Reader Bob") == 1, "blame leaked into the inactive split: " .. shown)
    lua("vim.cmd('setlocal modified')")
    await("return require('config.blame').status().reason=='Unsaved changes'", "setting modified did not hide blame")
    lua("vim.cmd('setlocal nomodified')")
    await("return require('config.blame').status().author=='Reader Bob'", "clearing modified did not restore blame")
    input("i")
    await("return require('config.blame').status().reason=='Insert mode'", "Insert mode did not suppress blame")
    assert(vim.wait(1500, function() return not screen():find("Reader Bob", 1, true) end, 10), "blame did not clear")
    assert(not screen():find("Reader Bob", 1, true), "blame remained visible during Insert mode")
    input("<Esc>")
    await("return require('config.blame').status().author=='Reader Bob'", "leaving Insert mode did not restore blame")
    input("<C-w>w")
    await("return require('config.blame').status().author=='Reader Alice'", "blame did not follow active split cursor")
    assert(vim.wait(1500, function() return count(screen(), "Reader Alice") == 1 end, 10), "blame did not follow split")
    shown = screen()
    assert(count(shown, "Reader Alice") == 1 and not shown:find("Reader Bob", 1, true), shown)
    lua("vim.cmd.GitBlameToggle()")
    assert(vim.wait(1500, function() return not screen():find("Reader Alice", 1, true) end, 10), "disabled blame did not clear")
    assert(not screen():find("Reader Alice", 1, true), "disable retained visible blame")
  end)
  timeout:stop(); timeout:close()
  pcall(vim.rpcnotify, child, "nvim_command", "qa!")
  if vim.fn.jobwait({ child }, 1000)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
  if not success then error(err) end
end)

test("editor teardown cancels pending work and clears attribution", function()
  edit(file, 2)
  vim.api.nvim_exec_autocmds("VimLeavePre", {})
  local s = blame.status()
  assert(not s.initialized and not s.pending and s.reason == "Stopped" and not s.text)
  vim.wait(300, function() return false end, 10)
  assert(not blame.status().pending and not blame.status().text)
end)

if failures > 0 then vim.cmd("cquit 1") end
print(tostring(passed) .. " blame tests passed")
vim.cmd("qa!")
