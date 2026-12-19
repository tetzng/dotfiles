local api = vim.api
local explorer = require("config.explorer")
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/explorer-decoration"
local passed, failures = 0, 0
vim.o.columns, vim.o.lines = 110, 36
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb")); file:write(text or "fixture\n"); file:close()
end
local function git(root, ...)
  local argv = { "git", "--literal-pathspecs", "-C", root }
  vim.list_extend(argv, { ... })
  local result = vim.system(argv, { env = { GIT_CONFIG_GLOBAL = "/dev/null", GIT_CONFIG_NOSYSTEM = "1" } }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
local root = base .. "/decor '$HOME 日本語"
write(root .. "/src/main.lua", "return 1\n")
write(root .. "/src/clean.py")
write(root .. "/README.md")
write(root .. "/stage.ts")
write(root .. "/both.json")
write(root .. "/removed/old.txt")
write(root .. "/rename/old.txt")
write(root .. "/.gitignore", "ignored.txt\n")
assert(vim.uv.fs_symlink(root .. "/README.md", root .. "/link.md"))
git(root, "init", "-b", "main")
git(root, "config", "user.name", "Explorer Test")
git(root, "config", "user.email", "explorer@example.invalid")
git(root, "add", "."); git(root, "commit", "-m", "fixture")
write(root .. "/src/main.lua", "return 2\n")
write(root .. "/stage.ts", "staged\n")
write(root .. "/both.json", "staged\n")
git(root, "add", "stage.ts", "both.json")
write(root .. "/both.json", "also unstaged\n")
assert(vim.uv.fs_unlink(root .. "/removed/old.txt"))
git(root, "mv", "rename/old.txt", "renamed.txt")
local odd = "new '$HOME :\tline\nname.lua"
write(root .. "/" .. odd)
write(root .. "/ignored.txt")
local function wait_for(fn, message)
  assert(vim.wait(4000, fn, 10), message)
end
local function row(view, path)
  for i, entry in ipairs(view.rows) do if entry.path == path then return i, entry end end
end
local function marks(view, path)
  local n = row(view, path)
  if not n then return {} end
  return api.nvim_buf_get_extmarks(view.buf, -1, { n - 1, 0 }, { n - 1, -1 }, { details = true })
end
local function badge(view, path, group)
  local text = ""
  for _, mark in ipairs(marks(view, path)) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      if chunk[2]:find(group or "ExplorerGit", 1, true) then text = text .. chunk[1] end
    end
  end
  return vim.trim(text)
end
local function marker(view, path)
  return badge(view, path, "ExplorerBuffer")
end
local function key(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end
local function choose(view, path)
  wait_for(function() return row(view, path) end, "missing row: " .. path)
  api.nvim_win_set_cursor(0, { row(view, path), 0 })
end
local function start(path)
  local view = assert(explorer.open({ cwd = path or root }))
  wait_for(function() return row(view, (path or root) .. "/README.md") or #view.rows > 3 end, "tree did not load")
  return view
end
local function ready(view)
  wait_for(function() return view.git and view.git.ready end, "Git status did not arrive")
end
local function test(name, fn)
  vim.cmd.tabnew()
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
  while #api.nvim_list_tabpages() > 1 do vim.cmd("tabclose!") end
  explorer.setup({})
end

test("compact directories preserve the deepest target and watch intermediate folders", function()
  local dir = base .. "/compact"
  local src, middle, last = dir .. "/src", dir .. "/src/components", dir .. "/src/components/ui"
  write(last .. "/item.txt")
  assert(vim.uv.fs_symlink(middle, dir .. "/alias"))
  local view = start(dir)
  for _, path in ipairs({ src, middle, last }) do
    wait_for(function() return row(view, path) end, "folder missing")
    choose(view, path)
    key("l")
  end
  wait_for(function() return row(view, last .. "/item.txt") end, "leaf missing")
  choose(view, src)
  key("gK")
  local line, entry = row(view, last)
  assert(entry.label:find("src/components/ui/", 1, true), entry.label)
  assert(api.nvim_win_get_cursor(0)[1] == line and view.positions[middle] == line)
  assert(row(view, last .. "/item.txt") and view.cache[src] and view.cache[middle])
  choose(view, dir .. "/alias"); key("l")
  wait_for(function() return row(view, dir .. "/alias/ui") end, "collapsed a symlink")
  local alias = row(view, dir .. "/alias")
  assert(alias and alias ~= row(view, dir .. "/alias/ui"))
  choose(view, last .. "/item.txt"); key("h")
  assert(api.nvim_win_get_cursor(0)[1] == view.positions[last])
  write(middle .. "/.second", "new")
  wait_for(function() return row(view, middle) and row(view, last) end, "missed intermediate directory change")
  key("gK")
  assert(row(view, src) and row(view, middle) and row(view, last))
end)

test("unknown directory entries preserve symlink identity", function()
  local dir = base .. "/unknown"
  write(dir .. "/target/file")
  assert(vim.uv.fs_symlink(dir .. "/target", dir .. "/alias"))
  local next_entry, entries = vim.uv.fs_scandir_next, nil
  vim.uv.fs_scandir_next = function(handle)
    local name, kind = next_entry(handle)
    return name, name and "unknown" or kind
  end
  require("config.explorer.tree").read(dir, function(found) entries = found end)
  local done = vim.wait(3000, function() return entries ~= nil end, 10)
  vim.uv.fs_scandir_next = next_entry
  assert(done and entries[1].name == "alias" and entries[1].link and entries[1].directory)
  assert(entries[2].name == "target" and not entries[2].link and entries[2].directory)
end)

test("Git filters retain changed ancestors and refresh after an external edit", function()
  local view = start()
  ready(view)
  assert(explorer.status().last_ms >= 0)
  choose(view, root .. "/src"); key("l")
  wait_for(function() return row(view, root .. "/src/clean.py") end, "child missing")
  key("gI")
  assert(not row(view, root .. "/ignored.txt") and row(view, root .. "/README.md"))
  key("gC")
  assert(row(view, root .. "/src/main.lua") and not row(view, root .. "/src/clean.py"))
  assert(not row(view, root .. "/README.md") and row(view, root .. "/renamed.txt"))
  write(root .. "/src/clean.py", "temporary\n")
  key("R")
  wait_for(function() return row(view, root .. "/src/clean.py") end, "changed child missing")
  write(root .. "/src/clean.py")
  key("gC")
  assert(row(view, root .. "/README.md") and not row(view, root .. "/ignored.txt"))
  key("gI")
  wait_for(function() return row(view, root .. "/ignored.txt") end, "ignored item not restored")
end)

test("Git filters survive moving the root within the same repository", function()
  local view = start()
  ready(view)
  key("gC")
  choose(view, root .. "/src"); key("g.")
  ready(view)
  wait_for(function() return row(view, root .. "/src/main.lua") end, "changed entry missing under new root")
  assert(not row(view, root .. "/src/clean.py"))
  key("-")
  ready(view)
  wait_for(function() return row(view, root .. "/stage.ts") end, "changed entry missing after ascent")
  assert(not row(view, root .. "/README.md"))
  key("<Cmd>ExplorerGitToggle<CR>")
  wait_for(function() return row(view, root .. "/README.md") end, "disabled Git kept its filter")
end)

test("a filename filter matches plain text and keeps directory navigation", function()
  local view = start()
  local input = vim.ui.input
  local function apply(value)
    vim.ui.input = function(_, callback) callback(value) end
    key("g/")
    vim.ui.input = input
  end
  apply(".MD")
  assert(row(view, root .. "/README.md") and row(view, root .. "/src") and not row(view, root .. "/stage.ts"))
  apply(nil)
  assert(not row(view, root .. "/stage.ts"))
  apply(".*")
  assert(not row(view, root .. "/README.md"))
  apply("")
  assert(row(view, root .. "/stage.ts"))
end)

test("preview shows saved text without loading the file or moving focus", function()
  local dir = base .. "/preview"
  local file = dir .. "/README.md"
  write(file, "Preview line\n" .. string.rep("abcdef", 8192))
  write(dir .. "/binary.bin", "\0hidden")
  local view = start(dir)
  choose(view, file)
  local win = api.nvim_get_current_win()
  key("<Space>p")
  assert(api.nvim_get_current_win() == win and vim.fn.bufnr(file) == -1)
  assert(view.preview and api.nvim_win_is_valid(view.preview))
  local buf = api.nvim_win_get_buf(view.preview)
  assert(not vim.bo[buf].modifiable and not vim.bo[buf].buflisted)
  assert(api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "Preview line")
  assert(api.nvim_buf_get_offset(buf, api.nvim_buf_line_count(buf)) < 40000)
  key("<Space>p")
  assert(not api.nvim_buf_is_valid(buf))
  choose(view, dir .. "/binary.bin")
  key("<Space>p")
  assert(not view.preview)
end)

test("file kinds and open folders have separate colored icons", function()
  local view = start()
  local function icon(path)
    local _, entry = row(view, path)
    assert(entry and entry.icon, "file kind icon is missing")
    local colored = false
    for _, mark in ipairs(marks(view, path)) do
      if mark[4].hl_group and mark[4].hl_group:find("ExplorerIcon", 1, true) then colored = true end
    end
    assert(colored, "icon has no separate highlight")
    return entry.icon
  end
  assert(icon(root .. "/README.md") ~= icon(root .. "/stage.ts"))
  assert(icon(root .. "/link.md") ~= icon(root .. "/README.md"), "link icon should take precedence")
  local closed = icon(root .. "/src")
  choose(view, root .. "/src"); key("l")
  wait_for(function() return row(view, root .. "/src/main.lua") end, "folder did not open")
  assert(closed ~= icon(root .. "/src"), "open folder icon did not change")
  assert(icon(root .. "/src/main.lua") ~= icon(root .. "/src/clean.py"))
end)

test("saved Git changes and collapsed parent folders show distinct badges", function()
  local view = start(); ready(view)
  assert(badge(view, root .. "/src") == "M", "collapsed parent misses modification")
  assert(badge(view, root .. "/stage.ts") == "✓", "staged file is indistinguishable")
  assert(badge(view, root .. "/both.json") == "✓ M", "partially staged file lost a state")
  assert(badge(view, root .. "/removed") == "D", "deleted child is invisible in parent")
  assert(badge(view, root .. "/renamed.txt") == "✓ R", "rename missing")
  assert(badge(view, root .. "/rename") == "✓ R", "rename source parent missing")
  assert(badge(view, root .. "/" .. odd) == "?", "literal untracked filename misparsed")
  assert(badge(view, root .. "/ignored.txt") == "" and badge(view, root .. "/README.md") == "")
  choose(view, root .. "/src"); key("l")
  wait_for(function() return row(view, root .. "/src/main.lua") end, "children missing")
  assert(badge(view, root .. "/src/main.lua") == "M")
  assert(badge(view, root .. "/src/clean.py") == "")
end)

test("refresh replaces old badges without changing selection or the Git index", function()
  local view = start(); ready(view)
  choose(view, root .. "/stage.ts")
  local before = assert(io.open(root .. "/.git/index", "rb")); local bytes = before:read("*a"); before:close()
  local stat = assert(vim.uv.fs_stat(root .. "/.git/index"))
  write(root .. "/README.md", "changed\n")
  key("R")
  wait_for(function() return badge(view, root .. "/README.md") == "M" end, "R did not update Git")
  assert(view.rows[api.nvim_win_get_cursor(0)[1]].path == root .. "/stage.ts")
  local after = assert(io.open(root .. "/.git/index", "rb")); assert(after:read("*a") == bytes); after:close()
  assert(vim.deep_equal(vim.uv.fs_stat(root .. "/.git/index").mtime, stat.mtime), "status refreshed index metadata")
  write(root .. "/README.md", "fixture\n"); key("R")
  wait_for(function() return badge(view, root .. "/README.md") == "" end, "clean file kept stale badge")
end)

test("Git status resolves linked worktrees and roots reached through symlinks", function()
  local worktree = base .. "/linked worktree"
  git(root, "worktree", "add", "-b", "decor-linked", worktree)
  write(worktree .. "/README.md", "linked change\n")
  local alias = base .. "/tree alias"; assert(vim.uv.fs_symlink(worktree, alias))
  local view = start(alias); ready(view)
  assert(badge(view, alias .. "/README.md") == "M", "symlink/worktree root mapping failed")
  explorer.open({ cwd = root }); ready(view)
  assert(badge(view, root .. "/README.md") == "", "previous repository status leaked")
end)

test("non Git directories stay usable and closing cancels pending updates", function()
  local plain = base .. "/plain tree"; write(plain .. "/README.md")
  local view = start(plain); ready(view)
  assert(badge(view, plain) == "" and badge(view, plain .. "/README.md") == "")
  for _ = 1, 5 do
    explorer.open({ cwd = root }); explorer.open({ cwd = plain })
  end
  key("q")
  vim.wait(100, function() return false end, 10)
  assert(not api.nvim_buf_is_valid(view.buf), "closed tree reopened")
end)

test("icon fallback and theme changes retain names, selection and status", function()
  local view = start(); ready(view)
  choose(view, root .. "/stage.ts")
  assert(vim.fn.exists(":ExplorerIconsToggle") == 2, "icon fallback command is missing")
  vim.cmd.ExplorerIconsToggle()
  local _, entry = row(view, root .. "/stage.ts")
  assert(entry.icon:match("^[%w%p ]+$"), "fallback still requires Nerd Font glyphs")
  assert(view.rows[api.nvim_win_get_cursor(0)[1]].path == root .. "/stage.ts")
  assert(badge(view, root .. "/stage.ts") == "✓")
  local dark = api.nvim_get_hl(0, { name = "ExplorerGitModified", link = false })
  vim.o.background = "light"
  local light = api.nvim_get_hl(0, { name = "ExplorerGitModified", link = false })
  assert(dark.fg and light.fg and dark.fg ~= light.fg, "theme did not update")
  vim.o.background = "dark"; vim.cmd.ExplorerIconsToggle()
end)

test("saving and Explorer creation refresh status without waiting for the polling interval", function()
  local view = start(); ready(view)
  local editor = view.targets[api.nvim_get_current_tabpage()]
  local win = api.nvim_get_current_win()
  local buf = vim.fn.bufadd(root .. "/README.md"); vim.fn.bufload(buf)
  api.nvim_set_current_win(editor); api.nvim_set_current_buf(buf)
  api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
  wait_for(function() return marker(view, root .. "/README.md") == "●" end, "modified marker missing")
  assert(badge(view, root .. "/README.md") == "", "unsaved buffer was reported as saved Git status")
  vim.cmd("silent write")
  assert(vim.wait(800, function() return badge(view, root .. "/README.md") == "M" end, 10), "save did not refresh status")
  assert(marker(view, root .. "/README.md") == "○", "save left a dirty marker")
  api.nvim_buf_set_lines(buf, 0, -1, false, { "fixture" }); vim.cmd("silent write")
  assert(vim.wait(800, function() return badge(view, root .. "/README.md") == "" end, 10))
  api.nvim_set_current_win(win); choose(view, root)
  local old_input = vim.ui.input
  vim.ui.input = function(_, callback) callback("created.lua") end
  key("a"); vim.ui.input = old_input
  assert(vim.wait(800, function() return badge(view, root .. "/created.lua") == "?" end, 10), "create did not refresh status")
end)

test("buffer markers track hidden, renamed and unloaded files even with Explorer Git disabled", function()
  local src, dest = root .. "/stage.ts", root .. "/renamed.txt"
  local buf = vim.fn.bufadd(src)
  vim.fn.bufload(buf)
  local view = start(); ready(view)
  assert(marker(view, src) == "○" and badge(view, src) == "✓")
  local cursor = api.nvim_win_get_cursor(0)
  vim.cmd.ExplorerGitToggle()
  assert(marker(view, src) == "○" and badge(view, src) == "")
  api.nvim_buf_set_lines(buf, 0, -1, false, { "not saved" })
  api.nvim_buf_set_name(buf, dest)
  wait_for(function() return marker(view, dest) == "●" and marker(view, src) == "" end, "renamed marker stale")
  assert(vim.deep_equal(cursor, api.nvim_win_get_cursor(0)), "background marker moved the tree")
  api.nvim_buf_delete(buf, { force = true, unload = true })
  wait_for(function() return marker(view, dest) == "" end, "unloaded buffer marker stale")
  vim.cmd.ExplorerGitToggle(); ready(view)
  assert(badge(view, dest) == "✓ R" and marker(view, dest) == "")
end)

test("buffer markers follow an Explorer rename through a directory symlink", function()
  local dir, alias = base .. "/marker-tree", base .. "/marker-alias"
  write(dir .. "/before.txt", "saved\n")
  assert(vim.uv.fs_symlink(dir, alias))
  local buf = vim.fn.bufadd(dir .. "/before.txt"); vim.fn.bufload(buf)
  api.nvim_buf_set_lines(buf, 0, -1, false, { "dirty" })
  local view = assert(explorer.open({ cwd = alias }))
  choose(view, alias .. "/before.txt")
  assert(marker(view, alias .. "/before.txt") == "●")
  local previous = vim.ui.input
  vim.ui.input = function(_, done) done("after.txt") end
  key("r")
  vim.ui.input = previous
  wait_for(function() return marker(view, alias .. "/after.txt") == "●" end, "rename lost marker")
  assert(vim.bo[buf].modified and vim.fn.readfile(dir .. "/after.txt")[1] == "saved")
  api.nvim_buf_delete(buf, { force = true })
  wait_for(function() return marker(view, alias .. "/after.txt") == "" end, "deleted buffer stayed marked")
end)

test("an external file link follows and marks its target while in-tree links keep their own rows", function()
  local repo, outside = base .. "/file-link-repo", base .. "/outside-link.txt"
  local target, inside = repo .. "/src/target.txt", repo .. "/inside-link.txt"
  write(repo .. "/.git/HEAD", "ref: refs/heads/main\n")
  write(repo .. "/start.txt"); write(target); write(repo .. "/other.txt")
  assert(vim.uv.fs_symlink(target, outside))
  assert(vim.uv.fs_symlink(repo .. "/other.txt", inside))
  local origin = api.nvim_get_current_win()
  vim.cmd.edit(repo .. "/start.txt")
  local view = assert(explorer.open())
  local win = api.nvim_get_current_win()
  wait_for(function() return row(view, repo .. "/start.txt") end, "tree did not load")
  api.nvim_set_current_win(origin)
  vim.cmd.edit(outside)
  local external = api.nvim_get_current_buf()
  assert(api.nvim_buf_get_name(external) == outside, "file link was not preserved in the editor")
  api.nvim_buf_set_lines(external, 0, -1, false, { "dirty" })
  wait_for(function() return view.current ~= repo .. "/start.txt" end, "external link was not followed")
  assert(view.root == repo, "external link moved Explorer away from the target repository")
  wait_for(function()
    return row(view, target) == api.nvim_win_get_cursor(win)[1] and marker(view, target) == "●"
  end, "target selection or dirty marker missing")
  assert(api.nvim_get_current_win() == origin and vim.bo[external].modified)
  vim.cmd.edit(inside)
  wait_for(function()
    return row(view, inside) == api.nvim_win_get_cursor(win)[1] and marker(view, inside) == "○"
  end, "in-tree link was replaced by its target")
  assert(marker(view, repo .. "/other.txt") == "" and marker(view, target) == "●")
  vim.cmd.tabnew()
  api.nvim_set_current_buf(external)
  local fresh = assert(explorer.open())
  assert(fresh.root == repo, "initial root did not resolve the external file link")
  wait_for(function() return marker(fresh, target) == "●" end, "fresh tree missed the linked buffer")
  assert(vim.fn.readfile(target)[1] == "fixture" and vim.uv.fs_lstat(outside).type == "link")
end)

test("unmerged files and their collapsed folder use conflict badges", function()
  local conflict = base .. "/conflict tree"
  write(conflict .. "/README.md"); write(conflict .. "/src/conflict.txt", "ours\n")
  git(conflict, "init", "-b", "main")
  local objects = {}
  for _, content in ipairs({ "base\n", "ours\n", "theirs\n" }) do
    local result = vim.system({ "git", "-C", conflict, "hash-object", "-w", "--stdin" }, { stdin = content }):wait()
    assert(result.code == 0); objects[#objects + 1] = vim.trim(result.stdout)
  end
  local records = {}
  for stage, object in ipairs(objects) do records[#records + 1] = "100644 " .. object .. " " .. stage .. "\tsrc/conflict.txt\n" end
  local updated = vim.system({ "git", "-C", conflict, "update-index", "--index-info" }, { stdin = table.concat(records) }):wait()
  assert(updated.code == 0, updated.stderr)
  local view = start(conflict); ready(view)
  assert(badge(view, conflict .. "/src") == "!", "unmerged parent looks staged")
  choose(view, conflict .. "/src"); key("l")
  wait_for(function() return row(view, conflict .. "/src/conflict.txt") end, "conflict file missing")
  assert(badge(view, conflict .. "/src/conflict.txt") == "!")
end)

test("external staging is observed while the Explorer stays open", function()
  local view = start(); ready(view)
  choose(view, root .. "/" .. odd)
  local line, entry = row(view, root .. "/" .. odd)
  api.nvim_win_set_cursor(0, { line, #entry.label - 1 })
  vim.cmd.redraw()
  local before = vim.fn.winsaveview()
  assert(badge(view, root .. "/both.json") == "✓ M")
  git(root, "add", "both.json")
  wait_for(function() return badge(view, root .. "/both.json") == "✓" end, "external index update remained stale")
  assert(vim.fn.winsaveview().col == before.col and vim.fn.winsaveview().leftcol == before.leftcol,
    "background Git update moved the cursor or horizontal view")
end)

test("Git failures clear obsolete badges and keep the tree usable", function()
  local view = start(); ready(view)
  local index = root .. "/.git/index"
  local file = assert(io.open(index, "rb")); local content = file:read("*a"); file:close()
  write(index, "invalid index\n")
  key("R")
  wait_for(function() return view.git.ready end, "Git error did not finish")
  local missing_badges = badge(view, root .. "/stage.ts") == ""
  local explained = view.git.reason == "Git unavailable"
  key("R")
  wait_for(function() return view.git.ready end, "Git retry did not finish")
  local still_visible = view.rows[1].label:find("[Git?]", 1, true)
  write(index, content)
  assert(missing_badges and explained, "failed status kept stale Git decorations")
  assert(still_visible, "repeated Git failure lost its visible indicator")
  choose(view, root .. "/README.md")
  assert(api.nvim_get_current_line():find("README.md", 1, true))
end)

test("attached UI renders icons and Git badges without covering long filenames", function()
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE" }, { rpc = true })
  assert(child > 0)
  local pid = vim.fn.jobpid(child)
  local function lua(code, ...)
    if vim.rpcrequest(child, "nvim_get_mode").blocking then return nil end
    return vim.rpcrequest(child, "nvim_exec_lua", code, { ... })
  end
  local function screen()
    return lua([[vim.cmd.redraw({bang=true}); local lines={};
      for r=1,vim.o.lines do local chars={}; for c=1,vim.o.columns do
        chars[#chars+1]=vim.fn.screenstring(r,c) end; lines[#lines+1]=table.concat(chars) end; return lines]])
  end
  local evidence = {}
  local function capture(label)
    evidence[#evidence + 1] = "=== " .. label .. " ==="
    local lines = screen(); vim.list_extend(evidence, lines)
    return table.concat(lines, "\n")
  end
  local ok, err = pcall(function()
    vim.rpcrequest(child, "nvim_ui_attach", 100, 30, { rgb = true })
    wait_for(function() return lua("return vim.v.vim_did_enter==1") end, "attached startup failed")
    lua([[local root=...; local buf=vim.fn.bufadd(root..'/README.md');vim.fn.bufload(buf);vim.api.nvim_set_current_buf(buf);
      vim.g.decor_source=buf
      vim.g.decor_view=require('config.explorer').open({cwd=root}).buf]], root)
    wait_for(function()
      return lua([[local ns=vim.api.nvim_get_namespaces().SelfExplorer;
        for _,mark in ipairs(vim.api.nvim_buf_get_extmarks(vim.g.decor_view,ns,0,-1,{details=true})) do
          for _,chunk in ipairs(mark[4].virt_text or {}) do
            if chunk[2]:find("ExplorerGit",1,true) then return true end
          end end; return false]])
    end, "attached Git badges did not arrive")
    local grid = capture("Explorer icons and Git - dark")
    assert(grid:find(" stage.ts", 1, true) and grid:find(" src/", 1, true), "icons are not on screen")
    local staged_row = grid:match("[^\n]*stage%.ts[^\n]*")
    assert(staged_row and staged_row:find("✓", 1, true), "staged badge is not on the file row")
    assert(grid:match("README%.md[^\n]*○"), "loaded file marker is not on screen")
    local function visible_marker(value)
      return lua([[local expected=...
        for _,mark in ipairs(vim.api.nvim_buf_get_extmarks(vim.g.decor_view,-1,0,-1,{details=true})) do
          for _,chunk in ipairs(mark[4].virt_text or {}) do
            if chunk[2]==expected then return true end
          end
        end
        return false]], value)
    end
    lua([[vim.api.nvim_buf_set_lines(vim.g.decor_source,0,-1,false,{"unsaved"})]])
    wait_for(function() return visible_marker("ExplorerBufferModified") end, "a hidden edit was not marked")
    assert(capture("Explorer modified buffer"):match("README%.md[^\n]*●"), "modified marker not on screen")
    lua([[vim.api.nvim_buf_call(vim.g.decor_source,function() vim.cmd("silent undo") end)]])
    wait_for(function() return visible_marker("ExplorerBufferOpen") end, "undo kept a modified marker")
    assert(lua("return vim.api.nvim_get_current_buf() == vim.g.decor_view"), "marker update moved focus")
    lua("vim.api.nvim_win_set_width(0,24)")
    local narrow = capture("Explorer icons and Git - width 24")
    local long_row = narrow:match("[^\n]*new '%$HOME[^\n]*")
    assert(long_row and long_row:find("new '$HOME :\\tline", 1, true), "Git badge covered the long filename")
    lua("vim.o.background='light';vim.cmd.colorscheme('catppuccin')")
    assert(capture("Explorer icons and Git - light"):find(" stage.ts", 1, true))
    lua("vim.cmd.ExplorerIconsToggle()")
    assert(capture("Explorer plain icons"):find("f stage.ts", 1, true))
    local history = lua("return vim.api.nvim_exec2('messages',{output=true}).output")
    assert(not history:find("Error executing", 1, true) and not history:find("stack traceback", 1, true), history)
  end)
  pcall(vim.rpcnotify, child, "nvim_command", "qa!")
  if vim.fn.jobwait({ child }, 1000)[1] == -1 then pcall(vim.uv.kill, pid, 9) end
  local output = vim.env.NVIM_EXPLORER_EVIDENCE_DIR or base
  vim.fn.writefile(evidence, output .. "/explorer-decoration-grids.txt")
  assert(ok, err)
end)

test("ignored names and icons dim together and Git toggles clear their decoration", function()
  local view = start(); ready(view)
  local function dimmed(path)
    local name, icon = false, false
    for _, mark in ipairs(marks(view, path)) do
      if mark[4].hl_group == "ExplorerGitIgnored" then
        if mark[3] == 0 then name = true else icon = true end
      end
    end
    return name and icon
  end
  assert(dimmed(root .. "/ignored.txt"), "ignored name and icon were not both dimmed")
  assert(not dimmed(root .. "/README.md"), "clean tracked file was dimmed")
  choose(view, root .. "/ignored.txt")
  local cursor = api.nvim_win_get_cursor(0)
  vim.cmd.ExplorerGitToggle()
  assert(not dimmed(root .. "/ignored.txt"), "disabled Git retained ignored color")
  assert(vim.deep_equal(cursor, api.nvim_win_get_cursor(0)), "toggle moved selection")
  vim.cmd.ExplorerGitToggle(); ready(view)
  assert(dimmed(root .. "/ignored.txt"), "reenabling did not restore ignored color")
  explorer.setup({ git = { show_ignored = false } }); ready(view)
  assert(not dimmed(root .. "/ignored.txt"), "show_ignored=false retained ignored color")
  assert(badge(view, root .. "/src") == "M", "ignore preference disabled ordinary Git status")
  explorer.setup({})
end)

print(string.format("Explorer decoration tests: %d passed, %d failed", passed, failures))
if failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
