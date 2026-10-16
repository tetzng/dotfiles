local M = {}
local api = vim.api
local paths = require("config.paths")
local tree = require("config.explorer.tree")
local operations = require("config.explorer.operations")
local git = require("config.explorer.git")
local appearance = require("config.explorer.appearance")
local preferences = require("config.preferences")
---@type ReaderExplorerOptions
local options = preferences.initial("explorer")
local initialized = false
local views = {}
local clipboard
local poll
local namespace = api.nvim_create_namespace("SelfExplorer")
local MAX_ROWS = 5000
local tree_options = { number = false, relativenumber = false, wrap = false, list = false,
  signcolumn = "no", foldcolumn = "0", foldenable = false, cursorline = true,
  winfixwidth = true, winfixbuf = true, scrolloff = 0, statusline = " Explorer ", winbar = "", fillchars = "eob: " }

local function notify(message)
  vim.notify(message, vim.log.levels.WARN, { title = "Explorer" })
end

local function windows(view, tab)
  local result = {}
  if not view.buf or not api.nvim_buf_is_valid(view.buf) then return result end
  for _, win in ipairs(tab and api.nvim_tabpage_list_wins(tab) or api.nvim_list_wins()) do
    if api.nvim_win_get_buf(win) == view.buf then result[#result + 1] = win end
  end
  return result
end

local function tree_window(view)
  local current = api.nvim_get_current_win()
  if api.nvim_win_get_buf(current) == view.buf then return current end
  return windows(view, api.nvim_get_current_tabpage())[1] or windows(view)[1]
end

local function visible(view)
  return tree_window(view) ~= nil
end

local function current_view()
  local win = api.nvim_get_current_win()
  local view = views[api.nvim_win_get_buf(win)]
  if view then return view, win end
  for _, candidate in ipairs(api.nvim_tabpage_list_wins(0)) do
    view = views[api.nvim_win_get_buf(candidate)]
    if view then return view, candidate end
  end
end

local function current_entry(view)
  local win = tree_window(view)
  return win and view.rows[api.nvim_win_get_cursor(win)[1]] or nil
end

local function editing_window(view)
  local tab = api.nvim_get_current_tabpage()
  local function suitable(win)
    return win and api.nvim_win_is_valid(win) and api.nvim_win_get_tabpage(win) == tab
      and api.nvim_win_get_config(win).relative == ""
      and vim.bo[api.nvim_win_get_buf(win)].buftype == ""
  end
  if suitable(view.targets[tab]) then return view.targets[tab] end
  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    if suitable(win) then view.targets[tab] = win; return win end
  end
  local buf = api.nvim_create_buf(true, false)
  local win = api.nvim_open_win(buf, false, { split = "right", win = tree_window(view) })
  for name, value in pairs(view.editor_options) do vim.wo[win][name] = value end
  view.targets[tab] = win
  return win
end

local render, decorate

local function refresh_git(view)
  view.git = view.git or {}
  if not options.git.enabled then
    git.cancel(view.git)
    view.git = { entries = {}, ready = true }
    if view.rows[1] then decorate(view) end
    return
  end
  git.refresh(view.git, view.root, function(changed_status)
    if changed_status and views[view.buf] == view and visible(view) then decorate(view) end
  end, { show_ignored = options.git.show_ignored })
end

local function start_poll()
  if poll or not next(views) or not options.git.enabled then return end
  poll = vim.uv.new_timer()
  poll:start(options.git.poll_interval_ms, options.git.poll_interval_ms, vim.schedule_wrap(function()
    for _, view in pairs(views) do
      if #windows(view, api.nvim_get_current_tabpage()) > 0 and view.git and view.git.repo and view.git.ready then
        refresh_git(view)
      end
    end
  end))
end

local function children(view, path)
  if view.cache[path] then return view.cache[path] end
  local result = { loading = true }
  view.cache[path] = result
  tree.read(path, function(entries, err, limited)
    if view.cache[path] ~= result then return end
    result.loading, result.entries, result.error, result.limited = false, entries, err, limited
    if visible(view) then render(view) end
  end)
  return result
end

local function header(view)
  return "Explorer hidden:" .. (view.hidden and "on" or "off")
    .. (clipboard and (" [" .. clipboard.kind .. "]") or " [?]")
    .. (view.git and view.git.reason and " [Git?]" or "")
end

decorate = function(view)
  if not view.rows[1] then return end
  local label = header(view)
  if view.rows[1].label ~= label then
    vim.bo[view.buf].modifiable = true
    api.nvim_buf_set_lines(view.buf, 0, 1, false, { label })
    vim.bo[view.buf].modifiable = false
    view.rows[1].label = label
  end
  -- Status-only updates must not rebuild lines or reset any window's cursor/scroll.
  api.nvim_buf_clear_namespace(view.buf, namespace, 0, -1)
  for i, row in ipairs(view.rows) do
    local status = row.path and git.status(view.git, row.path)
    row.badges = appearance.badges(status)
    local highlight = appearance.name_highlight(status) or row.highlight
    if highlight then
      api.nvim_buf_set_extmark(view.buf, namespace, i - 1, 0, {
        end_col = #row.label, hl_group = highlight,
      })
    end
    if row.icon then
      api.nvim_buf_set_extmark(view.buf, namespace, i - 1, row.icon_col, {
        end_col = row.icon_col + #row.icon,
        hl_group = status and status.ignored and "ExplorerGitIgnored" or row.icon_highlight, priority = 110,
      })
    end
    if #row.badges > 0 then
      api.nvim_buf_set_extmark(view.buf, namespace, i - 1, 0, {
        virt_text = row.badges, virt_text_pos = "eol_right_align", hl_mode = "combine",
      })
    end
  end
end

render = function(view)
  local shown, selections = windows(view), {}
  if #shown == 0 then return end
  -- Native splits may share this buffer; preserve each window's own selection.
  for _, win in ipairs(shown) do
    local entry = view.rows[api.nvim_win_get_cursor(win)[1]]
    selections[win] = view.pending[win] or (entry and (entry.path or entry.parent)) or view.root
  end
  local rows = { { label = header(view), highlight = "Title" } }
  local loading = false
  local function add(node, depth)
    if #rows >= MAX_ROWS then return end
    local directory = node.directory
    local name = node.name or vim.fs.basename(node.path)
    local icon, icon_highlight = appearance.icon(node, view.expanded[node.path], options.icons)
    local prefix = string.rep("  ", depth)
    local row = { path = node.path, parent = node.parent, directory = directory,
      label = prefix .. icon .. " " .. paths.display(name) .. (directory and name ~= "/" and "/" or "") .. (node.link and " ->" or ""),
      icon = icon, icon_col = #prefix, icon_highlight = icon_highlight,
      highlight = directory and "Directory" or node.link and "Special" or nil }
    rows[#rows + 1] = row
    if not directory or not view.expanded[node.path] then return end
    local result = children(view, node.path)
    local function message(text)
      if #rows < MAX_ROWS then
        rows[#rows + 1] = { parent = node.path, label = string.rep("  ", depth + 1) .. text, highlight = "Comment" }
      end
    end
    if result.loading then loading = true; message("Loading...")
    elseif result.error then message("Cannot read: " .. paths.display(result.error))
    else
      local shown = 0
      for _, child in ipairs(result.entries) do
        if #rows >= MAX_ROWS then break end
        if view.hidden or not child.hidden then
          child.parent = node.path
          add(child, depth + 1)
          shown = shown + 1
        end
      end
      if shown == 0 then message("(empty)") end
      if result.limited then message("Entry limit reached; use search.") end
    end
  end
  add({ path = view.root, directory = true, name = view.root == "/" and "/" or vim.fs.basename(view.root) }, 0)
  if #rows >= MAX_ROWS then rows[#rows + 1] = { label = "View limit reached; collapse folders or use search.", highlight = "Comment" } end
  view.rows = rows
  local text, positions = {}, {}
  for i, row in ipairs(rows) do
    text[i] = row.label
    if row.path then positions[row.path] = i end
  end
  vim.bo[view.buf].modifiable = true
  api.nvim_buf_set_lines(view.buf, 0, -1, false, text)
  vim.bo[view.buf].modifiable = false
  decorate(view)
  view.pending = {}
  for _, win in ipairs(shown) do
    local wanted = selections[win]
    if loading and not positions[wanted] then view.pending[win] = wanted end
    while wanted and not positions[wanted] and tree.contains(view.root, wanted) and wanted ~= view.root do
      wanted = vim.fs.dirname(wanted)
    end
    api.nvim_win_set_cursor(win, { positions[wanted] or 2, 0 })
  end
end

local function activate(view, action, expand_only)
  local entry = current_entry(view)
  if not entry or not entry.path then return end
  if entry.directory then
    if entry.path == view.root and view.expanded[entry.path] then return end
    if view.expanded[entry.path] then
      if expand_only then return end
      view.expanded[entry.path] = nil
    else
      if tree.is_cycle(view.root, entry.path) then notify("Cannot expand a symlink to an ancestor directory."); return end
      view.expanded[entry.path] = true
    end
    render(view)
    return
  end
  local stat = vim.uv.fs_stat(entry.path)
  if not stat or stat.type ~= "file" then notify("Cannot open file: " .. paths.display(entry.path)); return end
  local ok, err = pcall(function()
    local buf = vim.fn.bufadd(entry.path)
    vim.fn.bufload(buf)
    vim.bo[buf].buflisted = true
    api.nvim_set_current_win(editing_window(view))
    local command = ({ vertical = "vsplit", horizontal = "split", tab = "tabnew" })[action]
    if command then api.nvim_cmd({ cmd = command }, {}) end
    api.nvim_set_current_buf(buf)
  end)
  if not ok then notify("Could not open file: " .. tostring(err)) end
end

local function parent(view)
  local entry = current_entry(view)
  if not entry then return end
  if entry.directory and entry.path ~= view.root and view.expanded[entry.path] then
    view.expanded[entry.path] = nil
    render(view)
  elseif entry.parent then
    for i, row in ipairs(view.rows) do
      if row.path == entry.parent then api.nvim_win_set_cursor(tree_window(view), { i, 0 }); return end
    end
  end
end

-- Resolve alternate directory spellings before the source disappears. Do not
-- follow a copied link's final component: the clipboard still owns that link.
local function aliases_before_change(src, dst)
  local stat = vim.uv.fs_lstat(src)
  if not stat or stat.type == "link" then return end
  local physical_src = vim.uv.fs_realpath(src)
  if not physical_src then return end
  local physical_dst = dst and ((vim.uv.fs_realpath(vim.fs.dirname(dst)) or vim.fs.dirname(dst)) .. "/" .. vim.fs.basename(dst))
  local aliases = { paths = {}, roots = {} }
  local function remember(path, root)
    if not path then return end
    local resolved
    if root then resolved = vim.uv.fs_realpath(path)
    else
      local parent_path = vim.uv.fs_realpath(vim.fs.dirname(path))
      if parent_path then resolved = parent_path .. "/" .. vim.fs.basename(path) end
    end
    if resolved and tree.contains(physical_src, resolved) then
      aliases[root and "roots" or "paths"][path] = physical_dst and (physical_dst .. resolved:sub(#physical_src + 1))
        or vim.fs.dirname(physical_src)
    end
  end
  for _, view in pairs(views) do
    remember(view.root, true)
    for path in pairs(view.expanded) do remember(path) end
    for _, row in ipairs(view.rows) do remember(row.path); remember(row.parent) end
  end
  if clipboard then remember(clipboard.path) end
  return aliases
end

local function remap(path, src, dst, aliases)
  if src and tree.contains(src, path) then
    return dst and (dst .. path:sub(#src + 1)) or vim.fs.dirname(src)
  end
  return aliases and aliases[path] or path
end

-- Keep every visible tree and its selection in sync, including other tabs.
local function changed(src, dst, origin, aliases)
  local path_aliases, root_aliases = aliases and aliases.paths, aliases and aliases.roots
  if clipboard and src and (tree.contains(src, clipboard.path) or (path_aliases and path_aliases[clipboard.path])) then
    clipboard = dst and { kind = clipboard.kind, path = remap(clipboard.path, src, dst, path_aliases) } or nil
  end
  for _, view in pairs(views) do
    for _, win in ipairs(windows(view)) do
      local entry = view.rows[api.nvim_win_get_cursor(win)[1]]
      view.pending[win] = remap((entry and (entry.path or entry.parent)) or view.root, src, dst, path_aliases)
    end
    view.root = remap(view.root, src, dst, root_aliases)
    local expanded = { [view.root] = true }
    for path in pairs(view.expanded) do
      if not src or dst or (not tree.contains(src, path) and not (path_aliases and path_aliases[path])) then
        expanded[remap(path, src, dst, path_aliases)] = true
      end
    end
    view.expanded, view.cache = expanded, {}
    vim.b[view.buf].explorer_root = view.root
    if view == origin and dst and tree.contains(view.root, dst) then
      local win, parent_path = tree_window(view), vim.fs.dirname(dst)
      if win then view.pending[win] = dst end
      while parent_path and tree.contains(view.root, parent_path) do
        view.expanded[parent_path] = true
        if parent_path == view.root then break end
        parent_path = vim.fs.dirname(parent_path)
      end
    end
    if src or dst then refresh_git(view) end
    render(view)
  end
end

local function selected(view, child_only)
  local entry = current_entry(view)
  if not entry or not entry.path then notify("Select a file or folder first."); return end
  if child_only and entry.path == view.root then notify("Choose a child item; the explorer root cannot be changed."); return end
  return entry
end

local function selected_directory(view)
  local entry = selected(view)
  return entry and (entry.directory and entry.path or vim.fs.dirname(entry.path))
end

local function resolve(parent_path, value)
  -- Do not expand environment variables or shell syntax in filenames.
  return vim.fs.normalize(value:sub(1, 1) == "/" and value or (parent_path .. "/" .. value), { expand_env = false })
end

local function create(view, kind)
  local dir = selected_directory(view)
  if not dir then return end
  vim.ui.input({ prompt = "New " .. kind .. " in " .. paths.display(dir) .. ": " }, function(value)
    if not value or value == "" then return end
    local result, err = operations.create(resolve(dir, value), kind)
    if not result then notify(err); return end
    changed(nil, result, view)
  end)
end

local function move(view, rename)
  local entry = selected(view, true)
  if not entry then return end
  local src = entry.path
  vim.ui.input({ prompt = (rename and "Rename: " or "Move to (path from selected parent): "),
    default = rename and vim.fs.basename(src) or src, completion = rename and nil or "file" }, function(value)
    if not value or value == "" then return end
    if rename and (value == "." or value == ".." or value:find("/", 1, true)) then
      notify("Enter a name without a path; use m to move the item."); return
    end
    local destination = resolve(vim.fs.dirname(src), value)
    local aliases = aliases_before_change(src, destination)
    local result, err = operations.move(src, destination)
    if not result then notify(err); return end
    changed(src, result, view, aliases)
  end)
end

local function set_clipboard(view, kind)
  local entry = selected(view, true)
  if not entry then return end
  clipboard = { path = entry.path, kind = kind }
  changed()
  vim.notify((kind == "cut" and "Cut: " or "Copy: ") .. paths.display(entry.path)
    .. "\nSelect a destination folder and press p. Press c to cancel.", vim.log.levels.INFO, { title = "Explorer" })
end

local function paste(view)
  if not clipboard then notify("File clipboard is empty; use y to copy or x to cut."); return end
  local dir = selected_directory(view)
  if not dir then return end
  local item = clipboard
  local destination = dir .. "/" .. vim.fs.basename(item.path)
  local aliases = item.kind == "cut" and aliases_before_change(item.path, destination) or nil
  local result, err = operations[item.kind == "cut" and "move" or "copy"](item.path, destination)
  if not result then notify(err); return end
  if item.kind == "cut" then clipboard = nil end
  changed(item.kind == "cut" and item.path or nil, result, view, aliases)
  vim.notify((item.kind == "cut" and "Moved to: " or "Copied to: ") .. paths.display(result), vim.log.levels.INFO, { title = "Explorer" })
end

local function trash(view)
  local entry = selected(view, true)
  if not entry then return end
  local path = entry.path
  vim.ui.select({ "Cancel", "Move to Explorer trash" }, { prompt = "Trash " .. paths.display(path) .. "?" }, function(_, choice)
    if choice ~= 2 then return end
    local aliases = aliases_before_change(path)
    local result, err = operations.trash(path)
    if not result then notify(err); return end
    changed(path, nil, view, aliases)
    vim.notify("Moved to Explorer trash. Press u to restore.", vim.log.levels.INFO, { title = "Explorer" })
  end)
end

function M.restore()
  M.setup()
  local entries = operations.trash_entries()
  if #entries == 0 then notify("Explorer trash is empty."); return end
  local view = current_view()
  vim.ui.select(entries, { prompt = "Restore from Explorer trash:", format_item = function(item)
    return os.date("%Y-%m-%d %H:%M", item.deleted_at) .. "  " .. paths.display(item.original)
  end }, function(item)
    if not item then return end
    local aliases = aliases_before_change(item.stored, item.original)
    local result, err = operations.restore(item.id)
    if not result then notify(err); return end
    changed(item.stored, result, view, aliases)
    vim.notify("Restored: " .. paths.display(result), vim.log.levels.INFO, { title = "Explorer" })
  end)
end

local function mouse(view, open)
  local position = vim.fn.getmousepos()
  if not api.nvim_win_is_valid(position.winid) or api.nvim_win_get_buf(position.winid) ~= view.buf then return end
  if position.line < 1 or position.line > #view.rows then return end
  api.nvim_set_current_win(position.winid)
  api.nvim_win_set_cursor(position.winid, { position.line, 0 })
  if open then activate(view) end
end

function M.close()
  local tab = api.nvim_get_current_tabpage()
  local view, win = current_view()
  if not view then return end
  local target = view.targets[tab]
  if #api.nvim_tabpage_list_wins(tab) == 1 then target = editing_window(view) end
  api.nvim_win_close(win, true)
  if target and api.nvim_win_is_valid(target) and api.nvim_win_get_tabpage(target) == tab then
    api.nvim_set_current_win(target)
  end
end

local function maps(view)
  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = view.buf, silent = true, desc = desc })
  end
  map("<CR>", function() activate(view) end, "Open file or toggle folder")
  map("l", function() activate(view, nil, true) end, "Open file or expand folder")
  map("h", function() parent(view) end, "Collapse folder or go to parent")
  map("<C-v>", function() activate(view, "vertical") end, "Open in vertical split")
  map("<C-x>", function() activate(view, "horizontal") end, "Open in horizontal split")
  map("<C-t>", function() activate(view, "tab") end, "Open in new tab")
  map(".", function() view.hidden = not view.hidden; render(view) end, "Toggle hidden files")
  map("a", function() create(view, "file") end, "Create file")
  map("A", function() create(view, "directory") end, "Create directory")
  map("r", function() move(view, true) end, "Rename selected item")
  map("m", function() move(view, false) end, "Move selected item")
  map("y", function() set_clipboard(view, "copy") end, "Copy selected item")
  map("x", function() set_clipboard(view, "cut") end, "Cut selected item")
  map("p", function() paste(view) end, "Paste into selected directory")
  map("c", function() clipboard = nil; changed() end, "Clear file clipboard")
  map("d", function() trash(view) end, "Move selected item to Explorer trash")
  map("u", M.restore, "Restore from Explorer trash")
  map("<LeftMouse>", function() mouse(view, false) end, "Select explorer item")
  map("<2-LeftMouse>", function() mouse(view, true) end, "Open file or toggle folder")
  map("R", function()
    view.cache = {}
    refresh_git(view)
    render(view)
  end, "Refresh tree")
  map("q", M.close, "Close explorer")
  map("<Esc>", M.close, "Close explorer")
  map("?", function()
    local entry = current_entry(view)
    local path = entry and (entry.path or entry.parent) or view.root
    local symbols = {}
    local status = git.status(view.git, path)
    for _, chunk in ipairs(appearance.badges(status)) do symbols[#symbols + 1] = chunk[1] end
    vim.notify("Root: " .. paths.display(view.root) .. "\nPath: " .. paths.display(path)
      .. (#symbols > 0 and ("\nGit (saved):" .. table.concat(symbols)) or "")
      .. (status and status.ignored and "\nGit: ignored" or "")
      .. (clipboard and ("\nClipboard (" .. clipboard.kind .. "): " .. paths.display(clipboard.path)) or "")
      .. (view.git and view.git.reason and ("\n" .. view.git.reason) or "")
      .. "\nGit (saved): ✓ staged  M modified  ? untracked\nD deleted  R renamed  C copied  ! conflict\nMuted names: ignored by Git.\nFolders include descendant changes. Unsaved edits are not Git status.\nExplorerIconsToggle: switch icon glyphs\nExplorerGitToggle: toggle Git decoration"
      .. "\nEnter/l: open  h: collapse/parent\nClick: select  Double-click: open/toggle\nCtrl-v/x/t: split/tab  .: hidden files\na/A: create file/folder  r: rename  m: move\ny/x: copy/cut  p: paste  c: clear clipboard\nd: trash (confirm)  u: restore\nR: refresh  q/Esc: close\nCtrl-p: find files  Space ff: search text\nSpace E: reveal current file",
      vim.log.levels.INFO, { title = "Explorer" })
  end, "Show explorer help")
  local function search(mode)
    api.nvim_set_current_win(editing_window(view))
    require("config.search")[mode]({ cwd = view.root })
  end
  map("<C-p>", function() search("files") end, "Find files in explorer root")
  map("<leader>ff", function() search("grep") end, "Search text in explorer root")
end

function M.open(opts)
  M.setup()
  opts = opts or {}
  local tab, origin = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
  local view, win = current_view()
  local filename = vim.bo.buftype == "" and api.nvim_buf_get_name(0) or ""
  local root = opts.cwd
  if not root or root == "" then
    root = view and view.root or paths.git_root(filename) or vim.fn.getcwd()
  end
  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"), { expand_env = false })
  if vim.fn.isdirectory(root) == 0 then notify("Directory not found: " .. paths.display(root)); return end
  if view then
    if root ~= view.root then view.root, view.cache, view.expanded, view.pending = root, {}, { [root] = true }, {} end
    vim.b[view.buf].explorer_root = root
    api.nvim_set_current_win(win)
    refresh_git(view)
    render(view)
    return view
  end
  if vim.o.columns < 60 then notify("Explorer requires a window of at least 60 columns."); return end
  view = { root = root, targets = { [tab] = origin }, hidden = options.show_hidden,
    cache = {}, expanded = { [root] = true }, pending = {}, rows = {}, editor_options = {} }
  for name in pairs(tree_options) do view.editor_options[name] = vim.wo[origin][name] end
  view.buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(view.buf, "Explorer://" .. view.buf)
  vim.bo[view.buf].filetype = "explorer"
  vim.bo[view.buf].bufhidden = "wipe"
  vim.bo[view.buf].swapfile = false
  vim.bo[view.buf].undofile = false
  vim.bo[view.buf].undolevels = -1
  views[view.buf] = view
  local ok, err = pcall(function()
    win = api.nvim_open_win(view.buf, true, { split = "left", win = -1, width = math.min(options.width, math.floor(vim.o.columns / 3)) })
    for name, value in pairs(tree_options) do vim.wo[win][name] = value end
    vim.b[view.buf].explorer_root = root
    maps(view)
    refresh_git(view)
    start_poll()
    render(view)
  end)
  if not ok then
    M.close()
    if api.nvim_buf_is_valid(view.buf) then api.nvim_buf_delete(view.buf, { force = true }) end
    notify("Could not open explorer: " .. tostring(err))
    return
  end
  return view
end

function M.toggle()
  if current_view() then M.close() else M.open() end
end

function M.reveal()
  local view = current_view()
  local filename = vim.bo.buftype == "" and api.nvim_buf_get_name(0) or ""
  if filename == "" and view then
    local tab = api.nvim_get_current_tabpage()
    local target = view.targets[tab]
    if target and api.nvim_win_is_valid(target) and api.nvim_win_get_tabpage(target) == tab then
      local buf = api.nvim_win_get_buf(target)
      if vim.bo[buf].buftype == "" then filename = api.nvim_buf_get_name(buf) end
    end
  end
  if filename == "" then notify("No file to reveal."); return end
  local root = view and tree.contains(view.root, filename) and view.root or paths.git_root(filename) or vim.fs.dirname(filename)
  view = M.open({ cwd = root })
  if not view then return end
  view.hidden, view.pending[tree_window(view)] = true, filename
  local dir = vim.fs.dirname(filename)
  while dir and tree.contains(root, dir) do
    view.expanded[dir] = true
    if dir == root then break end
    dir = vim.fs.dirname(dir)
  end
  render(view)
end

function M.status()
  local view = current_view()
  return { icons = options.icons, show_hidden = options.show_hidden, width = options.width,
    git = vim.deepcopy(options.git), options = vim.deepcopy(options),
    root = view and view.root, hidden = view and view.hidden,
    reason = view and view.git and view.git.reason, open = view ~= nil }
end

---@param opts? ReaderExplorerOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  options = preferences.resolve("explorer", opts == nil and options or opts)
  if poll then poll:stop(); poll:close(); poll = nil end
  appearance.highlights()
  if initialized then
    for _, view in pairs(views) do refresh_git(view); render(view) end
    start_poll()
    return
  end
  initialized = true
  api.nvim_create_user_command("Explorer", function(command)
    if command.args == "" then M.toggle() else M.open({ cwd = command.args }) end
  end, { nargs = "?", complete = "dir", desc = "Toggle file explorer or open a directory" })
  api.nvim_create_user_command("ExplorerReveal", M.reveal, { desc = "Reveal current file in explorer" })
  api.nvim_create_user_command("ExplorerRestore", M.restore, { desc = "Restore a file from Explorer trash" })
  api.nvim_create_user_command("ExplorerIconsToggle", function()
    options.icons = not options.icons
    for _, view in pairs(views) do render(view) end
  end, { desc = "Toggle Nerd Font explorer icons" })
  api.nvim_create_user_command("ExplorerGitToggle", function()
    options.git.enabled = not options.git.enabled
    if poll then poll:stop(); poll:close(); poll = nil end
    for _, view in pairs(views) do refresh_git(view) end
    start_poll()
  end, { desc = "Toggle saved Git status in Explorer" })
  local group = api.nvim_create_augroup("SelfExplorer", { clear = true })
  api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, { group = group, callback = function()
    local tab = api.nvim_get_current_tabpage()
    local win = api.nvim_get_current_win()
    if vim.bo.buftype ~= "" or api.nvim_win_get_config(win).relative ~= "" then return end
    for _, view in pairs(views) do
      if #windows(view, tab) > 0 then
        view.targets[tab] = win
      end
    end
  end })
  api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(event)
    local view = views[event.buf]
    if view then
      if view.git then git.cancel(view.git) end
      views[event.buf], view.cache = nil, {}
      if not next(views) and poll then poll:stop(); poll:close(); poll = nil end
    end
  end })
  api.nvim_create_autocmd({ "BufWritePost", "FocusGained", "TermClose", "TabEnter" }, { group = group, callback = function()
    for _, view in pairs(views) do
      if #windows(view, api.nvim_get_current_tabpage()) > 0 then refresh_git(view) end
    end
  end })
  api.nvim_create_autocmd({ "ColorScheme", "OptionSet" }, { group = group, callback = function(event)
    if event.event == "ColorScheme" or event.match == "background" then appearance.highlights() end
  end })
  api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function()
    if poll then poll:stop(); poll:close(); poll = nil end
    for _, view in pairs(views) do if view.git then git.cancel(view.git) end end
  end })
  api.nvim_create_autocmd("TabClosed", { group = group, callback = function()
    for _, view in pairs(views) do
      for tab in pairs(view.targets) do
        if not api.nvim_tabpage_is_valid(tab) then view.targets[tab] = nil end
      end
    end
  end })
end

return M
