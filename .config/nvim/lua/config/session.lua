local M = {}
local api = vim.api
local project = require("config.project")
local max_windows = 20

local function snapshot(root, node)
  local kind, value = node[1], node[2]
  if kind == "leaf" then
    local buf = api.nvim_win_get_buf(value)
    if vim.bo[buf].buftype ~= "" then return end
    local file = project.file(root, api.nvim_buf_get_name(buf))
    if file then
      return { file = file, cursor = api.nvim_win_get_cursor(value), active = value == api.nvim_get_current_win() }
    end
    return
  end
  local children = {}
  for _, child in ipairs(value) do children[#children + 1] = snapshot(root, child) end
  if #children == 1 then return children[1] end
  if #children > 1 then return { kind = kind, children = children } end
end

local function valid(root, layout)
  local count = 0
  local function visit(node, depth)
    if type(node) ~= "table" or depth > max_windows then return false end
    if node.file then
      count = count + 1
      local cursor = node.cursor
      return count <= max_windows and type(node.file) == "string" and not node.file:find("%z")
        and project.file(root, node.file) == node.file and type(cursor) == "table"
        and type(cursor[1]) == "number" and cursor[1] >= 1 and cursor[1] % 1 == 0
        and type(cursor[2]) == "number" and cursor[2] >= 0 and cursor[2] % 1 == 0
    end
    if node.kind ~= "row" and node.kind ~= "col" or not vim.islist(node.children) or #node.children < 2 then return false end
    for _, child in ipairs(node.children) do
      if not visit(child, depth + 1) then return false end
    end
    return true
  end
  return visit(layout, 1)
end

function M.save()
  local root = project.root()
  local layout = root and snapshot(root, vim.fn.winlayout())
  if not layout then vim.notify("No eligible files in this tab."); return end
  if not valid(root, layout) or not project.write(root, "session", layout) then
    vim.notify("Could not save project session.")
    return
  end
  vim.notify("Project session saved.")
end

local function display(node, win)
  if node.file then
    local buf = vim.fn.bufadd(node.file)
    if buf <= 0 or vim.uv.fs_realpath(api.nvim_buf_get_name(buf)) ~= node.file then error("File changed") end
    vim.bo[buf].buflisted = true
    api.nvim_win_set_buf(win, buf)
    local row = math.min(node.cursor[1], api.nvim_buf_line_count(buf))
    local text = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    api.nvim_win_set_cursor(win, { row, math.min(node.cursor[2], #text) })
    return node.active and win or nil
  end
  local windows = { win }
  for i = 2, #node.children do
    windows[i] = api.nvim_open_win(api.nvim_win_get_buf(win), false,
      { win = windows[i - 1], split = node.kind == "row" and "right" or "below" })
  end
  local active
  for i, child in ipairs(node.children) do active = display(child, windows[i]) or active end
  return active
end

function M.restore()
  local root = project.root()
  local layout = project.read(root, "session")
  if not valid(root, layout) then vim.notify("Project session unavailable."); return end
  local original = api.nvim_get_current_tabpage()
  local ok = pcall(function()
    vim.cmd.tabnew()
    local active = display(layout, api.nvim_get_current_win())
    if active then api.nvim_set_current_win(active) end
  end)
  if not ok then
    if api.nvim_get_current_tabpage() ~= original then pcall(vim.cmd.tabclose) end
    vim.notify("Could not restore project session. Check the files and available window space.")
  end
end

return M
