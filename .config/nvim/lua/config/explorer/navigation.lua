local M = {}
local api = vim.api
local paths = require("config.paths")
local tree = require("config.explorer.tree")

function M.editor(win, tab)
  return win and api.nvim_win_is_valid(win) and api.nvim_win_get_tabpage(win) == tab
    and api.nvim_win_get_config(win).relative == "" and not vim.wo[win].previewwindow
    and vim.bo[api.nvim_win_get_buf(win)].buftype == ""
end

function M.file(win, tab)
  if not M.editor(win, tab) then return end
  local path = api.nvim_buf_get_name(api.nvim_win_get_buf(win))
  if path == "" or path:match("^%a[%w+.-]*://") then return end
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type == "file" then return path end
end

local function physical(path)
  local dir = vim.uv.fs_realpath(vim.fs.dirname(path))
  return dir and vim.fs.joinpath(dir, vim.fs.basename(path)) or path
end

function M.entry_path(root, file, real_root)
  local real_file = physical(file)
  if tree.contains(root, file) and (real_file == file or not tree.is_cycle(root, vim.fs.dirname(file))) then
    return file
  end
  real_root = real_root or vim.uv.fs_realpath(root)
  if real_root and tree.contains(real_root, real_file) then
    return vim.fs.joinpath(root, real_file:sub(#real_root + 1))
  end
end

function M.under(root, file, real_root)
  if not file then return end
  local entry = M.entry_path(root, file, real_root)
  if entry then return entry end
  local target = vim.uv.fs_realpath(file)
  if target and target ~= file then return M.entry_path(root, target, real_root) end
end

function M.root(file)
  local cwd = vim.fn.getcwd()
  if not file then return cwd end
  local entry = physical(file)
  local repo = paths.git_root(file) or (entry ~= file and paths.git_root(entry))
  if repo then return repo end
  local target = vim.uv.fs_realpath(file)
  return (target and target ~= entry and paths.git_root(target))
    or (M.under(cwd, file) and cwd) or vim.fs.dirname(file)
end

function M.hidden(root, path)
  local relative = path:sub(#root + 1)
  return relative:sub(1, 1) == "." or relative:find("/.", 1, true)
end

function M.expand(view, path, automatic)
  local changed = false
  while path and path ~= view.root and tree.contains(view.root, path) do
    if not view.expanded[path] or not automatic then
      view.expanded[path] = automatic and "auto" or true
      changed = true
    end
    path = vim.fs.dirname(path)
  end
  return changed
end

function M.collapse_automatic(view, file)
  local changed = false
  for path, kind in pairs(view.expanded) do
    if kind == "auto" and not tree.contains(path, file) then
      view.expanded[path] = nil
      changed = true
    end
  end
  return changed
end

return M
