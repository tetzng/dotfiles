local backend = require("config.explorer.git")
local passed, failures = 0, 0
local base = assert(vim.uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. "/explorer-ignored"
vim.env.GIT_CONFIG_GLOBAL, vim.env.GIT_CONFIG_NOSYSTEM = "/dev/null", "1"
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb")); file:write(text or "fixture\n"); file:close()
end
local function read(path)
  local file = assert(io.open(path, "rb")); local text = file:read("*a"); file:close(); return text
end
local function git(root, ...)
  local argv = { "git", "--no-optional-locks", "--literal-pathspecs", "-C", root }
  vim.list_extend(argv, { ... })
  local result = vim.system(argv):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
local function init(root)
  vim.fn.mkdir(root, "p")
  git(root, "init", "-b", "main")
  git(root, "config", "user.name", "Explorer Ignore Test")
  git(root, "config", "user.email", "explorer@example.invalid")
end
local function refresh(root, opts, state)
  state = state or {}
  local called, changed = false, nil
  backend.refresh(state, root, function(value) called, changed = true, value end, opts)
  assert(vim.wait(5000, function() return called and state.ready end, 10), "Git refresh did not finish")
  return state, changed
end
local function ignored(state, path)
  local status = backend.status(state, path)
  return status and status.ignored or false
end
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end

local root = base .. "/repository '$HOME 日本語"
init(root)
write(root .. "/.gitignore", table.concat({
  "node_modules/", "cache/", "patterns/*", "!patterns/keep.txt", "*.ignored", "*.log", "ignored-link",
}, "\n") .. "\n")
write(root .. "/tracked-parent/clean.txt")
write(root .. "/cache/tracked.txt")
write(root .. "/cache/deep/tracked.txt")
write(root .. "/tracked.ignored")
write(root .. "/stage.txt")
write(root .. "/modified.txt")
git(root, "add", ".")
git(root, "add", "-f", "cache/tracked.txt", "cache/deep/tracked.txt", "tracked.ignored")
git(root, "commit", "-m", "fixture")
write(root .. "/node_modules/package/deep/file.js")
write(root .. "/cache/generated.txt")
write(root .. "/cache/deep/generated.txt")
write(root .. "/cache/free/child/file.txt")
write(root .. "/patterns/drop.txt")
write(root .. "/patterns/keep.txt")
write(root .. "/tracked-parent/build.log")
write(root .. "/only-ignored/file.log")
local odd = "日本語 '$HOME :[x]\tline\nname.ignored"
write(root .. "/" .. odd)
write(root .. "/stage.txt", "staged\n"); git(root, "add", "stage.txt")
write(root .. "/modified.txt", "modified\n")
write(root .. "/new.txt")

test("ignored directory descendants are classified without dimming repository ancestors", function()
  local state = refresh(root)
  assert(ignored(state, root .. "/node_modules"), "ignored directory was not classified")
  assert(ignored(state, root .. "/node_modules/package"), "opened ignored child directory lost its status")
  assert(ignored(state, root .. "/node_modules/package/deep/file.js"), "opened ignored file lost its status")
  assert(not ignored(state, root), "ignored child dimmed the repository root")
  assert(not ignored(state, root .. "/tracked-parent"), "ignored leaf dimmed its tracked parent")
  assert(ignored(state, root .. "/tracked-parent/build.log"))
  assert(not ignored(state, root .. "/only-ignored"), "a parent without an ignore match was dimmed")
  assert(ignored(state, root .. "/only-ignored/file.log"))
end)

test("force-tracked files and their ancestors remain exempt from directory ignore patterns", function()
  local state = refresh(root)
  assert(ignored(state, root .. "/cache/generated.txt"), "ignored sibling was not classified")
  assert(ignored(state, root .. "/cache/free/child/file.txt"), "ignored subtree was not classified")
  assert(ignored(state, root .. "/cache/deep/generated.txt"))
  for _, path in ipairs({ "cache", "cache/tracked.txt", "cache/deep", "cache/deep/tracked.txt", "tracked.ignored" }) do
    assert(not ignored(state, root .. "/" .. path), "force-tracked path was dimmed: " .. path)
  end
end)

test("negated patterns and literal Japanese special filenames retain distinct states", function()
  local state = refresh(root)
  assert(ignored(state, root .. "/patterns/drop.txt"))
  assert(not ignored(state, root .. "/patterns/keep.txt"), "negated pattern remained ignored")
  assert(backend.status(state, root .. "/patterns/keep.txt").untracked)
  assert(ignored(state, root .. "/" .. odd), "NUL-delimited literal filename was not preserved")
end)

test("ignored-only statuses have no change flags while existing saved changes still aggregate", function()
  local state = refresh(root)
  assert(vim.deep_equal(backend.status(state, root .. "/node_modules"), { ignored = true }), "ignored item acquired a change badge")
  assert(vim.deep_equal(backend.status(state, root .. "/node_modules/package/deep/file.js"), { ignored = true }))
  assert(backend.status(state, root .. "/stage.txt").staged)
  assert(backend.status(state, root .. "/modified.txt").modified)
  assert(backend.status(state, root .. "/new.txt").untracked)
  local parent = backend.status(state, root)
  assert(parent.staged and parent.modified and parent.untracked and not parent.ignored, "normal parent aggregation regressed")
end)

test("show_ignored false clears ignored results without suppressing other Git status", function()
  local state = refresh(root)
  assert(ignored(state, root .. "/node_modules/package/deep/file.js"))
  local changed
  state, changed = refresh(root, { show_ignored = false }, state)
  assert(changed and not ignored(state, root .. "/node_modules"))
  assert(not ignored(state, root .. "/node_modules/package/deep/file.js"), "ignored prefix survived disabling")
  assert(backend.status(state, root .. "/modified.txt").modified)
  state = refresh(root, { show_ignored = true }, state)
  assert(ignored(state, root .. "/node_modules/package/deep/file.js"))
end)

test("refresh reports a change when only an ignored directory prefix changes", function()
  local isolated = base .. "/prefix-change"
  init(isolated); write(isolated .. "/.gitignore", "generated\n"); git(isolated, "add", "."); git(isolated, "commit", "-m", "fixture")
  write(isolated .. "/generated")
  local state = refresh(isolated)
  assert(ignored(state, isolated .. "/generated"))
  assert(vim.uv.fs_unlink(isolated .. "/generated")); write(isolated .. "/generated/file.txt")
  local changed
  state, changed = refresh(isolated, nil, state)
  assert(changed, "replacing an ignored file with an ignored directory did not trigger redraw")
  assert(ignored(state, isolated .. "/generated/file.txt"))
  assert(vim.uv.fs_unlink(isolated .. "/generated/file.txt")); assert(vim.uv.fs_rmdir(isolated .. "/generated"))
  write(isolated .. "/generated")
  state, changed = refresh(isolated, nil, state)
  assert(changed, "replacing an ignored directory with an ignored file did not trigger redraw")
  assert(not ignored(state, isolated .. "/generated/file.txt"), "old ignored prefix survived refresh")
end)

test("staged deletions retain their badges when the worktree copy becomes ignored", function()
  local isolated = base .. "/staged-removal"
  init(isolated); write(isolated .. "/.gitignore", "generated/\n"); write(isolated .. "/generated/tracked.txt")
  git(isolated, "add", ".gitignore"); git(isolated, "add", "-f", "generated/tracked.txt"); git(isolated, "commit", "-m", "fixture")
  git(isolated, "rm", "--cached", "generated/tracked.txt"); write(isolated .. "/generated/other.txt")
  local state = refresh(isolated)
  for _, path in ipairs({ "", "/generated", "/generated/tracked.txt" }) do
    local status = backend.status(state, isolated .. path)
    assert(status.staged and status.deleted and not status.ignored, "ignored classification hid a staged deletion: " .. path)
  end
  assert(ignored(state, isolated .. "/generated/other.txt"))
end)

test("synchronous work before a refresh does not consume the Git deadline", function()
  vim.uv.sleep(2100)
  local state = refresh(root)
  assert(not state.reason, state.reason)
  assert(ignored(state, root .. "/tracked-parent/build.log"))
end)

test("large ignored trees use a directory record without exhausting the status record limit", function()
  local isolated = base .. "/large-ignored-tree"
  init(isolated); write(isolated .. "/.gitignore", "node_modules/\n"); git(isolated, "add", "."); git(isolated, "commit", "-m", "fixture")
  for i = 1, 10005 do write(isolated .. "/node_modules/package-" .. i .. ".js") end
  local state = refresh(isolated)
  assert(not state.reason, state.reason)
  assert(ignored(state, isolated .. "/node_modules/package-10005.js"), "large ignored tree was dropped")
end)

test("linked worktrees and symlink roots map ignored descendants to the physical repository", function()
  local worktree = base .. "/linked worktree"
  git(root, "worktree", "add", "-b", "ignored-linked", worktree, "HEAD")
  write(worktree .. "/node_modules/package/file.js")
  write(worktree .. "/cache/generated.txt")
  local alias = base .. "/tree alias"; assert(vim.uv.fs_symlink(worktree, alias))
  local state = refresh(alias)
  assert(ignored(state, alias .. "/node_modules/package/file.js"))
  assert(ignored(state, alias .. "/cache/generated.txt"))
  assert(not ignored(state, alias .. "/cache/tracked.txt"), "worktree tracked exemption was lost")
  state = refresh(worktree .. "/cache", nil, state)
  assert(ignored(state, worktree .. "/cache/generated.txt"), "repository subdirectory mapping failed")
  assert(not ignored(state, worktree .. "/cache/tracked.txt"))
end)

test("ignored symlinks classify their own Git path without classifying their target", function()
  local target = base .. "/outside-target"; write(target .. "/file.txt")
  assert(vim.uv.fs_symlink(target, root .. "/ignored-link"))
  local state = refresh(root)
  assert(ignored(state, root .. "/ignored-link"), "ignored symlink was not classified")
  assert(not ignored(state, root .. "/ignored-link/file.txt"), "symlink leaf became a directory prefix")
  assert(not ignored(state, target .. "/file.txt"), "status escaped the Explorer root")
end)

test("nested repositories use the selected root repository's ignore rules", function()
  local outer = base .. "/nested-repositories"; init(outer)
  write(outer .. "/.gitignore", "ignored-nested/\n"); git(outer, "add", "."); git(outer, "commit", "-m", "outer")
  for _, name in ipairs({ "nested", "ignored-nested" }) do
    local nested = outer .. "/" .. name; init(nested)
    write(nested .. "/.gitignore", "*.log\n"); write(nested .. "/tracked.txt")
    git(nested, "add", "."); git(nested, "commit", "-m", "nested")
    write(nested .. "/generated.log")
  end
  local state = refresh(outer)
  assert(backend.status(state, outer .. "/nested").untracked)
  assert(not ignored(state, outer .. "/nested/generated.log"), "nested rules leaked into the outer repository")
  assert(ignored(state, outer .. "/ignored-nested/tracked.txt"), "outer ignored directory lost its descendants")
  state = refresh(outer .. "/ignored-nested", nil, state)
  assert(not ignored(state, outer .. "/ignored-nested/tracked.txt"), "outer ignored prefix leaked after entering nested root")
  assert(ignored(state, outer .. "/ignored-nested/generated.log"))
end)

test("submodule descendants are classified only when that submodule is the Explorer root", function()
  local outer, source = base .. "/superproject", base .. "/submodule-source"
  init(source); write(source .. "/.gitignore", "*.log\n"); write(source .. "/tracked.txt")
  git(source, "add", "."); git(source, "commit", "-m", "module")
  init(outer); write(outer .. "/.gitignore", "module/\n"); git(outer, "add", "."); git(outer, "commit", "-m", "outer")
  git(outer, "-c", "protocol.file.allow=always", "submodule", "add", "-f", source, "module")
  git(outer, "commit", "-m", "add module")
  write(outer .. "/module/generated.log")
  local state = refresh(outer)
  assert(not ignored(state, outer .. "/module"), "tracked gitlink was treated as ignored")
  assert(not ignored(state, outer .. "/module/generated.log"), "superproject interpreted submodule paths")
  state = refresh(outer .. "/module", nil, state)
  assert(ignored(state, outer .. "/module/generated.log"))
  assert(not ignored(state, outer .. "/module/tracked.txt"))
end)

test("failed and non-repository refreshes clear prior ignored classifications", function()
  local isolated = base .. "/failure"; init(isolated)
  write(isolated .. "/.gitignore", "generated/\n"); git(isolated, "add", "."); git(isolated, "commit", "-m", "fixture")
  write(isolated .. "/generated/file.txt")
  local state = refresh(isolated)
  assert(ignored(state, isolated .. "/generated/file.txt"))
  write(isolated .. "/.git/index", "invalid index\n")
  state = refresh(isolated, nil, state)
  assert(state.reason and not ignored(state, isolated .. "/generated/file.txt"), "failed status retained ignored data")
  local plain = base .. "/plain"; write(plain .. "/file.txt")
  state = refresh(plain, nil, state)
  assert(state.ready and not state.repo and not state.reason)
  assert(vim.tbl_isempty(state.entries) and not ignored(state, plain .. "/file.txt"))
end)

test("cancelled refreshes cannot overwrite a newer root or disabled ignored option", function()
  local state, stale_callbacks = {}, 0
  for _ = 1, 8 do backend.refresh(state, root, function() stale_callbacks = stale_callbacks + 1 end) end
  state = refresh(root, { show_ignored = false }, state)
  vim.wait(100, function() return false end, 10)
  assert(stale_callbacks == 0 and not ignored(state, root .. "/node_modules/package/deep/file.js"))
  backend.refresh(state, root, function() stale_callbacks = stale_callbacks + 1 end)
  local plain = base .. "/cancel-plain"; write(plain .. "/file.txt")
  state = refresh(plain, nil, state)
  vim.wait(100, function() return false end, 10)
  assert(stale_callbacks == 0 and state.root == plain and not state.repo and vim.tbl_isempty(state.entries))
  backend.refresh(state, root, function() stale_callbacks = stale_callbacks + 1 end)
  backend.cancel(state)
  vim.wait(100, function() return false end, 10)
  assert(stale_callbacks == 0 and not state.job, "cancelled callback restored stale state")
end)

test("ignored status refresh does not write or refresh index metadata", function()
  local before, stat = read(root .. "/.git/index"), assert(vim.uv.fs_stat(root .. "/.git/index"))
  local state = refresh(root)
  assert(ignored(state, root .. "/node_modules/package/deep/file.js"))
  assert(read(root .. "/.git/index") == before, "index contents changed")
  assert(vim.deep_equal(vim.uv.fs_stat(root .. "/.git/index").mtime, stat.mtime), "index metadata changed")
end)

print(string.format("Explorer ignored tests: %d passed, %d failed", passed, failures))
if failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
