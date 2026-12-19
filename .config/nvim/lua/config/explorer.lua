local M = {}
local api = vim.api
local paths = require("config.paths")
local tree = require("config.explorer.tree")
local navigation = require("config.explorer.navigation")
local watch = require("config.explorer.watch")
local operations = require("config.explorer.operations")
local git = require("config.explorer.git")
local appearance = require("config.explorer.appearance")
local preferences = require("config.preferences")
---@type ReaderExplorerOptions
local options = preferences.initial("explorer")
local initialized = false
local views, remembered = {}, {}
local clipboard
local poll
local pending_keys = api.nvim_create_namespace("SelfExplorerPending")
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
  if navigation.editor(view.targets[tab], tab) then return view.targets[tab] end
  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    if navigation.editor(win, tab) then view.targets[tab] = win; return win end
  end
  local buf = api.nvim_create_buf(true, false)
  local win = api.nvim_open_win(buf, false, { split = "right", win = tree_window(view) })
  for name, value in pairs(view.editor_options) do vim.wo[win][name] = value end
  view.targets[tab] = win
  return win
end

local render, decorate, last_ms

local function refresh_git(view)
  view.git = view.git or {}
  if not options.git.enabled then
    git.cancel(view.git)
    local filtered = view.changes_only or view.hide_ignored
    view.changes_only, view.hide_ignored = false, false
    view.git = { entries = {}, ready = true }
    if view.rows[1] then
      if filtered then render(view) else decorate(view) end
    end
    return
  end
  local started = vim.uv.hrtime()
  git.refresh(view.git, view.root, function(changed_status)
    if views[view.buf] ~= view or not visible(view) then return end
    if view.git.repo and not view.git.reason then last_ms = (vim.uv.hrtime() - started) / 1e6 end
    if view.changes_only or view.hide_ignored then
      if not view.git.repo or view.git.reason then
        view.changes_only, view.hide_ignored = false, false
        notify("Git filters cleared because status is unavailable.")
        render(view)
      elseif changed_status then render(view) end
    elseif changed_status then decorate(view) end
  end, { show_ignored = view.hide_ignored or options.git.show_ignored })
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
  tree.stamp(path, function(stamp)
    if view.cache[path] ~= result then return end
    result.stamp = stamp
    tree.read(path, function(entries, err, limited)
      if view.cache[path] ~= result then return end
      result.loading, result.entries, result.error, result.limited = false, entries, err, limited
      if visible(view) then render(view) end
    end)
  end)
  return result
end

local function header(view)
  return "Explorer" .. (view.changes_only and " [changes]" or "") .. (view.hide_ignored and " [-ignored]" or "")
    .. (view.filter and " [" .. paths.display(view.filter) .. "]" or "")
    .. (view.pinned and " [pin]" or "") .. " hidden:" .. (view.hidden and "on" or "off")
    .. (clipboard and (" [" .. clipboard.kind .. "]") or " [?]")
    .. (view.git and view.git.reason and " [Git?]" or "")
end

local function update_header(view)
  if not view.rows[1] then return end
  local label = header(view)
  if view.rows[1].label ~= label then
    vim.bo[view.buf].modifiable = true
    api.nvim_buf_set_lines(view.buf, 0, 1, false, { label })
    vim.bo[view.buf].modifiable = false
    view.rows[1].label = label
  end
end

decorate = function(view)
  update_header(view)
  appearance.decorate(view)
end

local function stop_pending_keys()
  vim.on_key(nil, pending_keys)
end

local function cancel_pending(view, win)
  if not view.pending[win] then return end
  view.pending[win] = nil
  if win == api.nvim_get_current_win() then stop_pending_keys() end
end

local function cancel_moved_selection()
  local win = api.nvim_get_current_win()
  local view = views[api.nvim_win_get_buf(win)]
  local pending = view and view.pending[win]
  if pending and pending.row and pending.row ~= api.nvim_win_get_cursor(win)[1] then
    cancel_pending(view, win)
  end
end

local function watch_pending_keys(view, win)
  if win == api.nvim_get_current_win() then
    vim.on_key(view.pending[win] and cancel_moved_selection or nil, pending_keys)
  end
end

local function matches(view, child)
  if child.hidden and not view.hidden then return false end
  if view.filter and not child.directory and not vim.fn.tolower(child.name):find(view.filter, 1, true) then return false end
  if not view.changes_only and not view.hide_ignored then return true end
  local status = git.status(view.git, child.path)
  if status and status.ignored then return false end
  return not view.changes_only or status ~= nil
end

render = function(view)
  if view.preview then require("config.explorer.preview").close(view) end
  local shown, selections = windows(view), {}
  if #shown == 0 then return end
  for _, win in ipairs(shown) do
    local saved = api.nvim_win_call(win, vim.fn.winsaveview)
    local entry, pending = view.rows[saved.lnum], view.pending[win]
    local wanted = pending and (not pending.row or saved.lnum == pending.row) and pending.path
    selections[win] = { saved = saved, path = wanted or (entry and (entry.path or entry.parent)) or view.root }
  end
  local rows = { { label = header(view), highlight = "Title" } }
  local directories = {}
  local loading = false
  local function add(node, depth)
    if #rows >= MAX_ROWS then return end
    local directory = node.directory
    if directory and node.link and view.expanded[node.path] and tree.is_cycle(view.root, node.path) then
      view.expanded[node.path] = nil
    end
    local name = node.name or vim.fs.basename(node.path)
    local parent, chain = node.parent, nil
    while view.compact and directory and node.path ~= view.root and not node.link and view.expanded[node.path] do
      local result = children(view, node.path)
      if result.loading or result.error or result.limited or #result.entries ~= 1 then break end
      local child = result.entries[1]
      if not child.directory or child.link or not matches(view, child) then break end
      chain = chain or {}
      chain[#chain + 1] = node.path
      directories[#directories + 1] = node.path
      node, name = child, name .. "/" .. child.name
    end
    local icon, icon_highlight = appearance.icon(node, view.expanded[node.path], options.icons)
    local prefix = string.rep("  ", depth)
    local row = { path = node.path, parent = parent, directory = directory, chain = chain,
      label = prefix .. icon .. " " .. paths.display(name) .. (directory and name ~= "/" and "/" or "") .. (node.link and " ->" or ""),
      icon = icon, icon_col = #prefix, icon_highlight = icon_highlight,
      highlight = directory and "Directory" or node.link and "Special" or nil }
    rows[#rows + 1] = row
    if not directory or not view.expanded[node.path] then return end
    directories[#directories + 1] = node.path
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
        if matches(view, child) then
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
    if row.chain then for _, path in ipairs(row.chain) do positions[path] = i end end
  end
  vim.bo[view.buf].modifiable = true
  api.nvim_buf_set_lines(view.buf, 0, -1, false, text)
  vim.bo[view.buf].modifiable = false
  view.positions, view.directories = positions, directories
  for path in pairs(view.cache) do
    if not positions[path] or not view.expanded[path] then view.cache[path] = nil end
  end
  decorate(view)
  appearance.current(view, options.follow.highlight_current)
  view.pending = {}
  for _, win in ipairs(shown) do
    local wanted, saved = selections[win].path, selections[win].saved
    while wanted and not positions[wanted] and tree.contains(view.root, wanted) and wanted ~= view.root do
      wanted = vim.fs.dirname(wanted)
    end
    local row = positions[wanted] or 2
    if not positions[selections[win].path] and (loading or selections[win].path == view.current) then
      view.pending[win] = { path = selections[win].path, row = row }
    end
    if row >= saved.topline and row < saved.topline + api.nvim_win_get_height(win) then
      saved.lnum = row
      api.nvim_win_call(win, function() vim.fn.winrestview(saved) end)
    else
      api.nvim_win_set_cursor(win, { row, 0 })
    end
    watch_pending_keys(view, win)
  end
end

local function set_root(view, root)
  view.root, view.cache, view.expanded, view.pending = root, {}, { [root] = true }, {}
  vim.b[view.buf].explorer_root = root
  appearance.read_buffers(view)
  refresh_git(view)
end

local function reveal(view, win, file, explicit)
  local follow = options.follow
  local path = navigation.under(view.root, file)
  local redraw = explicit
  view.pending[win] = nil
  if not path and file and not explicit and follow.enabled and follow.change_root and not view.pinned then
    local root = navigation.root(file)
    if vim.fn.isdirectory(root) == 1 then
      set_root(view, root)
      path, redraw = navigation.under(root, file), true
    end
  end
  view.current = path
  if path and (explicit or follow.enabled) and (view.hidden or not navigation.hidden(view.root, path)) then
    if follow.auto_collapse then redraw = navigation.collapse_automatic(view, path) or redraw end
    if explicit or follow.auto_expand then
      redraw = navigation.expand(view, vim.fs.dirname(path), true) or redraw
    end
    if not redraw and view.positions[path] then
      api.nvim_win_set_cursor(win, { view.positions[path], 0 })
    else
      view.pending[win] = { path = path }
      redraw = true
    end
  end
  if redraw then render(view) else appearance.current(view, follow.highlight_current) end
end

local function activate(view, action, expand_only)
  local entry = current_entry(view)
  if not entry or not entry.path then return end
  if entry.directory then
    cancel_pending(view, tree_window(view))
    if entry.path == view.root and view.expanded[entry.path] then return end
    if view.expanded[entry.path] then
      if expand_only then return end
      view.expanded[entry.path] = nil
    else
      if tree.is_cycle(view.root, entry.path) then notify("Cannot expand a symlink to an ancestor directory."); return end
      navigation.expand(view, entry.path)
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
  cancel_pending(view, tree_window(view))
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
    remember(view.current)
    for path in pairs(view.expanded) do remember(path) end
    for _, row in ipairs(view.rows) do remember(row.path); remember(row.parent) end
  end
  for _, state in pairs(remembered) do
    remember(state.root, true)
    for path in pairs(state.expanded) do remember(path) end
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

local function changed(src, dst, origin, aliases)
  local path_aliases, root_aliases = aliases and aliases.paths, aliases and aliases.roots
  local function affected(path)
    return src and (tree.contains(src, path) or (path_aliases and path_aliases[path]))
  end
  local function remap_inside(view, path)
    return navigation.entry_path(view.root, remap(path, src, dst, path_aliases))
  end
  if clipboard and affected(clipboard.path) then
    clipboard = dst and { kind = clipboard.kind, path = remap(clipboard.path, src, dst, path_aliases) } or nil
  end
  local function remap_folders(view)
    if not src then return end
    view.root = remap(view.root, src, dst, root_aliases)
    local expanded = { [view.root] = true }
    for path, kind in pairs(view.expanded) do
      if dst or not affected(path) then
        local mapped = remap_inside(view, path)
        if mapped and mapped ~= view.root then expanded[mapped] = kind end
      end
    end
    view.expanded = expanded
  end
  for _, state in pairs(remembered) do remap_folders(state) end
  for _, view in pairs(views) do
    remap_folders(view)
    for _, win in ipairs(windows(view)) do
      local entry = view.rows[api.nvim_win_get_cursor(win)[1]]
      local path = entry and (entry.path or entry.parent)
      view.pending[win] = { path = path and remap_inside(view, path) or view.root }
    end
    if view.current and src then
      view.current = (dst or not affected(view.current)) and remap_inside(view, view.current) or nil
    end
    view.cache = {}
    appearance.read_buffers(view)
    vim.b[view.buf].explorer_root = view.root
    if view == origin and dst and tree.contains(view.root, dst) then
      local win = tree_window(view)
      if win then view.pending[win] = { path = dst } end
      navigation.expand(view, vim.fs.dirname(dst))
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
  if not kind then
    clipboard = nil
  else
    local entry = selected(view, true)
    if not entry then return end
    clipboard = { path = entry.path, kind = kind }
    vim.notify((kind == "cut" and "Cut: " or "Copy: ") .. paths.display(entry.path)
      .. "\nSelect a destination folder and press p. Press c to cancel.", vim.log.levels.INFO, { title = "Explorer" })
  end
  for _, other in pairs(views) do update_header(other) end
end

local function copy_path(view, kind)
  local entry = selected(view)
  if not entry then return end
  local value = entry.path
  if kind == "name" then value = vim.fs.basename(value)
  elseif kind == "relative" then
    value = value == view.root and "." or value:sub(#view.root + 1):gsub("^/", "")
  end
  vim.fn.setreg(vim.v.register, value, "v")
  vim.notify("Copied: " .. paths.display(value), vim.log.levels.INFO, { title = "Explorer" })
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
  cancel_pending(view, position.winid)
  api.nvim_set_current_win(position.winid)
  api.nvim_win_set_cursor(position.winid, { position.line, 0 })
  if open then activate(view) end
end

function M.close()
  local tab = api.nvim_get_current_tabpage()
  local view, win = current_view()
  if not view then return end
  if view.preview then require("config.explorer.preview").close(view) end
  local target = view.targets[tab]
  if #api.nvim_tabpage_list_wins(tab) == 1 then target = editing_window(view) end
  api.nvim_win_close(win, true)
  if target and api.nvim_win_is_valid(target) and api.nvim_win_get_tabpage(target) == tab then
    api.nvim_set_current_win(target)
  end
end

local function collapse(view, keep_current)
  view.expanded, view.pending = { [view.root] = true }, {}
  local win = tree_window(view)
  if keep_current and view.current then
    reveal(view, win, view.current, true)
  else
    view.pending[win] = { path = view.root }
    render(view)
  end
end

local function change_root(view, root)
  if not root or root == view.root then return end
  if vim.fn.isdirectory(root) == 0 then notify("Directory not found: " .. paths.display(root)); return end
  local previous = view.root
  set_root(view, root)
  local tab = api.nvim_get_current_tabpage()
  view.current = navigation.under(root, navigation.file(view.targets[tab], tab))
  view.pending[tree_window(view)] = { path = tree.contains(root, previous) and previous or root }
  render(view)
end

local function maps(view)
  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = view.buf, silent = true, desc = desc })
  end
  map("<CR>", function() activate(view) end, "Open file or toggle folder")
  map("l", function() activate(view, nil, true) end, "Open file or expand folder")
  map("h", function() parent(view) end, "Collapse folder or go to parent")
  map("zM", function() collapse(view, false) end, "Collapse all folders")
  map("zC", function() collapse(view, true) end, "Collapse all except the active file's ancestors")
  map("g.", function() change_root(view, selected_directory(view)) end, "Set the selected directory as root")
  map("-", function() change_root(view, vim.fs.dirname(view.root)) end, "Move root to parent directory")
  map("P", function() view.pinned = not view.pinned; update_header(view) end, "Pin or unpin the root")
  map("<C-v>", function() activate(view, "vertical") end, "Open in vertical split")
  map("<C-x>", function() activate(view, "horizontal") end, "Open in horizontal split")
  map("<C-t>", function() activate(view, "tab") end, "Open in new tab")
  map(".", function() view.hidden = not view.hidden; render(view) end, "Toggle hidden files")
  local function filter_git(key)
    if not options.git.enabled or not view.git.repo or view.git.reason then
      notify("Git status is unavailable.")
      return
    end
    view[key] = not view[key]
    if key == "hide_ignored" and not options.git.show_ignored then refresh_git(view) end
    render(view)
  end
  map("gK", function() view.compact = not view.compact; render(view) end, "Toggle compact folder chains")
  map("gC", function() filter_git("changes_only") end, "Toggle changed paths only")
  map("<leader>p", function()
    require("config.explorer.preview").toggle(view, current_entry(view))
  end, "Preview saved text")
  map("gI", function() filter_git("hide_ignored") end, "Toggle ignored paths")
  map("g/", function()
    vim.ui.input({ prompt = "Filename contains (empty clears): ", default = view.filter or "" }, function(value)
      if not value or views[view.buf] ~= view then return end
      view.filter = value ~= "" and vim.fn.tolower(value) or nil
      render(view)
    end)
  end, "Filter files by name")
  map("a", function() create(view, "file") end, "Create file")
  map("A", function() create(view, "directory") end, "Create directory")
  map("r", function() move(view, true) end, "Rename selected item")
  map("m", function() move(view, false) end, "Move selected item")
  map("y", function() set_clipboard(view, "copy") end, "Copy selected item")
  map("x", function() set_clipboard(view, "cut") end, "Cut selected item")
  map("p", function() paste(view) end, "Paste into selected directory")
  map("c", function() set_clipboard(view) end, "Clear file clipboard")
  map("<leader>ca", function() copy_path(view, "absolute") end, "Copy absolute path")
  map("<leader>cr", function() copy_path(view, "relative") end, "Copy root-relative path")
  map("<leader>cn", function() copy_path(view, "name") end, "Copy basename")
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
    vim.notify("Root: " .. paths.display(view.root) .. (view.pinned and " [pin]" or "") .. "\nPath: " .. paths.display(path)
      .. (#symbols > 0 and ("\nGit (saved):" .. table.concat(symbols)) or "")
      .. (status and status.ignored and "\nGit: ignored" or "")
      .. (clipboard and ("\nClipboard (" .. clipboard.kind .. "): " .. paths.display(clipboard.path)) or "")
      .. (view.git and view.git.reason and ("\n" .. view.git.reason) or "")
      .. "\nBuffers: ○ loaded  ● unsaved"
      .. "\ngC: changed only  gI: hide ignored  g/: filename filter  gK: compact folders  Space p: preview"
      .. "\nzM: collapse all  zC: keep current ancestors\ng.: set root  -: parent root  P: pin/unpin"
      .. "\nSpace ca/cr/cn: copy absolute path/relative path/basename"
      .. "\nSpace sf/sg: find files/search text in selection  gF: reveal in Finder"
      .. "\nGit (saved): ✓ staged  M modified  ? untracked\nD deleted  R renamed  C copied  ! conflict\nMuted names: ignored by Git.\nFolders include descendant changes. Unsaved edits are not Git status.\nExplorerIconsToggle: switch icon glyphs\nExplorerGitToggle: toggle Git decoration"
      .. "\nEnter/l: open  h: collapse/parent\nClick: select  Double-click: open/toggle\nCtrl-v/x/t: split/tab  .: hidden files\na/A: create file/folder  r: rename  m: move\ny/x: copy/cut  p: paste  c: clear clipboard\nd: trash (confirm)  u: restore\nR: refresh  q/Esc: close\nCtrl-p: find files  Space ff: search text\nSpace E: reveal current file",
      vim.log.levels.INFO, { title = "Explorer" })
  end, "Show explorer help")
  local function search(mode, subtree)
    local cwd = view.root
    if subtree then cwd = selected_directory(view) end
    if not cwd then return end
    api.nvim_set_current_win(editing_window(view))
    require("config.search")[mode]({ cwd = cwd })
  end
  map("<C-p>", function() search("files") end, "Find files in explorer root")
  map("<leader>ff", function() search("grep") end, "Search text in explorer root")
  map("<leader>sf", function() search("files", true) end, "Find files in selected directory")
  map("<leader>sg", function() search("grep", true) end, "Search text in selected directory")
  if vim.fn.has("mac") == 1 then
    map("gF", function()
      local entry = selected(view)
      if not entry then return end
      vim.system({ "/usr/bin/open", "-R", entry.path }, {}, vim.schedule_wrap(function(result)
        if result.code ~= 0 then notify("Could not reveal the selection in Finder.") end
      end))
    end, "Reveal selection in Finder")
  end
end

local function create_view(root, saved)
  local view = { root = root, targets = {}, hidden = options.show_hidden, focus = {},
    pinned = false, cache = {}, expanded = { [root] = true }, pending = {}, rows = {}, positions = {}, editor_options = {} }
  appearance.read_buffers(view)
  if saved then view.hidden = saved.hidden end
  if saved and saved.root == root then
    view.pinned, view.expanded = saved.pinned, vim.deepcopy(saved.expanded)
  end
  view.buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(view.buf, "Explorer://" .. view.buf)
  vim.bo[view.buf].filetype = "explorer"
  vim.bo[view.buf].bufhidden = "wipe"
  vim.bo[view.buf].swapfile = false
  vim.bo[view.buf].undofile = false
  vim.bo[view.buf].undolevels = -1
  vim.b[view.buf].explorer_root = root
  views[view.buf] = view
  api.nvim_create_autocmd("WinLeave", { group = "SelfExplorer", buffer = view.buf, callback = stop_pending_keys })
  api.nvim_create_autocmd("CursorMoved", { group = "SelfExplorer", buffer = view.buf, callback = cancel_moved_selection })
  maps(view)
  return view
end

local function separate_tab(view, win, tab)
  if #windows(view, tab) == #windows(view) then return view end
  local copy = create_view(view.root, view)
  copy.editor_options = view.editor_options
  for path, result in pairs(view.cache) do
    if not result.loading then
      copy.cache[path] = vim.tbl_extend("force", {}, result)
      copy.cache[path].checking = nil
    end
  end
  local entry = view.rows[api.nvim_win_get_cursor(win)[1]]
  if entry then copy.pending[win] = { path = entry.path or entry.parent or view.root } end
  vim.wo[win].winfixbuf = false
  local ok, err = pcall(api.nvim_win_set_buf, win, copy.buf)
  vim.wo[win].winfixbuf = true
  if not ok then
    api.nvim_buf_delete(copy.buf, { force = true })
    notify("Could not separate Explorer tabs: " .. tostring(err))
    return view
  end
  view.focus[tab] = nil
  render(copy)
  return copy
end

function M.open(opts)
  M.setup()
  opts = opts or {}
  local tab, origin = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
  local view, win = current_view()
  local filename = navigation.file(origin, tab) or (view and navigation.file(view.targets[tab], tab))
  local saved = remembered[tab]
  local root = opts.cwd
  if not root or root == "" then
    local restore = saved and vim.fn.isdirectory(saved.root) == 1
      and (saved.pinned or not filename or navigation.under(saved.root, filename))
    root = (view and view.root) or (restore and saved.root) or navigation.root(filename)
  end
  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"), { expand_env = false })
  if vim.fn.isdirectory(root) == 0 then notify("Directory not found: " .. paths.display(root)); return end
  if view then
    if navigation.editor(origin, tab) then view.targets[tab] = origin end
    if root ~= view.root then set_root(view, root) else refresh_git(view) end
    api.nvim_set_current_win(win)
    reveal(view, win, filename, true)
    return view
  end
  if vim.o.columns < 60 then notify("Explorer requires a window of at least 60 columns."); return end
  view = create_view(root, saved)
  view.targets[tab] = origin
  remembered[tab] = nil
  for name in pairs(tree_options) do view.editor_options[name] = vim.wo[origin][name] end
  local ok, err = pcall(function()
    win = api.nvim_open_win(view.buf, true, { split = "left", win = -1, width = math.min(options.width, math.floor(vim.o.columns / 3)) })
    for name, value in pairs(tree_options) do vim.wo[win][name] = value end
    refresh_git(view)
    start_poll()
    watch.start(current_view, render, appearance.check_buffers)
    reveal(view, win, filename, true)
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

function M.toggle_icons()
  M.setup()
  options.icons = not options.icons
  for _, view in pairs(views) do render(view) end
end

function M.toggle_git()
  M.setup()
  options.git.enabled = not options.git.enabled
  if poll then poll:stop(); poll:close(); poll = nil end
  for _, view in pairs(views) do refresh_git(view) end
  start_poll()
end

function M.reveal()
  local view = current_view()
  local tab = api.nvim_get_current_tabpage()
  local file = navigation.file(api.nvim_get_current_win(), tab) or (view and navigation.file(view.targets[tab], tab))
  if not file then notify("No file to reveal."); return end
  local state = view or remembered[tab]
  if state and vim.fn.isdirectory(state.root) == 0 then state = nil end
  local root = state and (state.pinned or navigation.under(state.root, file)) and state.root or navigation.root(file)
  if state and state.pinned and not navigation.under(state.root, file) then
    notify("File outside pinned root. Press P in Explorer to unpin.")
  end
  M.open({ cwd = root })
end

function M.status()
  local view = current_view()
  return { icons = options.icons, show_hidden = options.show_hidden, width = options.width,
    git = vim.deepcopy(options.git), follow = vim.deepcopy(options.follow), options = vim.deepcopy(options),
    root = view and view.root, hidden = view and view.hidden, pinned = view and view.pinned,
    reason = view and view.git and view.git.reason, open = view ~= nil, last_ms = last_ms }
end

---@param opts? ReaderExplorerOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  if opts ~= nil then options = preferences.resolve("explorer", opts) end
  if poll then poll:stop(); poll:close(); poll = nil end
  appearance.highlights()
  if initialized then
    for _, view in pairs(views) do refresh_git(view); render(view) end
    start_poll()
    return
  end
  initialized = true
  local group = api.nvim_create_augroup("SelfExplorer", { clear = true })
  local refresh_scheduled = false
  local function refresh_buffers(event)
    if refresh_scheduled or not next(views) then return end
    if event.event ~= "TabEnter" and vim.bo[event.buf].buftype ~= "" then return end
    refresh_scheduled = true
    vim.schedule(function()
      refresh_scheduled = false
      local view = current_view()
      if not view then return end
      appearance.refresh_buffers(view)
      if view.current and not view.markers[view.current] then
        local tab = api.nvim_get_current_tabpage()
        view.current = navigation.under(view.root, navigation.file(view.targets[tab], tab))
        appearance.current(view, options.follow.highlight_current)
      end
    end)
  end
  api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufWritePost", "BufFilePost",
    "BufUnload", "BufDelete", "BufWipeout", "TabEnter" }, { group = group, callback = refresh_buffers })
  if vim.fn.exists("##BufModifiedSet") == 1 then
    api.nvim_create_autocmd("BufModifiedSet", { group = group, callback = refresh_buffers })
  end
  api.nvim_create_autocmd("OptionSet", { group = group, pattern = "modified", callback = refresh_buffers })
  api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TabEnter", "BufFilePost" }, { group = group, callback = function(event)
    if not next(views) or event.buf ~= api.nvim_get_current_buf() then return end
    local view, tree_win = current_view()
    if not view then return end
    local tab, win = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
    if event.event == "TabEnter" then view = separate_tab(view, tree_win, tab) end
    if win == tree_win then
      view.focus[tab] = win
      watch_pending_keys(view, win)
      return
    end
    if not navigation.editor(win, tab) then return end
    view.targets[tab] = win
    if view.scheduled then return end
    view.scheduled = true
    vim.schedule(function()
      view.scheduled = false
      if views[view.buf] ~= view or current_view() ~= view then return end
      local active, editor = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
      if view.targets[active] ~= editor or not navigation.editor(editor, active) then return end
      local target = view.focus[active]
      if not target or not api.nvim_win_is_valid(target) or api.nvim_win_get_buf(target) ~= view.buf
        or api.nvim_win_get_tabpage(target) ~= active then target = tree_window(view) end
      reveal(view, target, navigation.file(editor, active), false)
    end)
  end })
  api.nvim_create_autocmd("WinClosed", { group = group, callback = function(event)
    local win = tonumber(event.match)
    if not next(views) or not win or not api.nvim_win_is_valid(win) then return end
    local view = views[api.nvim_win_get_buf(win)]
    if not view then return end
    local tab = api.nvim_win_get_tabpage(win)
    if #windows(view, tab) == 1 then
      remembered[tab] = { root = view.root, hidden = view.hidden, pinned = view.pinned,
        expanded = view.expanded }
    end
    cancel_pending(view, win)
  end })
  api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(event)
    local view = views[event.buf]
    if view then
      if view.git then git.cancel(view.git) end
      views[event.buf], view.cache = nil, {}
      if not next(views) then watch.stop() end
      if not next(views) and poll then poll:stop(); poll:close(); poll = nil end
    end
  end })
  api.nvim_create_autocmd({ "BufWritePost", "FocusGained", "TermClose", "TabEnter" }, { group = group, callback = function()
    for _, view in pairs(views) do
      if #windows(view, api.nvim_get_current_tabpage()) > 0 then refresh_git(view) end
    end
  end })
  require("config.theme").on_change(group, appearance.highlights)
  api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function()
    watch.stop()
    if poll then poll:stop(); poll:close(); poll = nil end
    for _, view in pairs(views) do if view.git then git.cancel(view.git) end end
  end })
  api.nvim_create_autocmd("TabClosed", { group = group, callback = function()
    for tab in pairs(remembered) do
      if not api.nvim_tabpage_is_valid(tab) then remembered[tab] = nil end
    end
    for _, view in pairs(views) do
      for tab in pairs(view.targets) do
        if not api.nvim_tabpage_is_valid(tab) then view.targets[tab], view.focus[tab] = nil, nil end
      end
    end
  end })
end

return M
