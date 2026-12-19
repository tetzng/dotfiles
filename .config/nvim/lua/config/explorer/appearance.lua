local M = {}
local api = vim.api
local git = require("config.explorer.git")
local navigation = require("config.explorer.navigation")
local namespace = api.nvim_create_namespace("SelfExplorer")
local current_namespace = api.nvim_create_namespace("SelfExplorerCurrent")
local check_hidden_buffers = vim.fn.exists("##BufModifiedSet") == 1
local icons = {
  lua = { "", "Blue" }, py = { "", "Yellow" }, rb = { "", "Red" },
  go = { "", "Teal" }, rs = { "", "Peach" }, js = { "", "Yellow" },
  ts = { "", "Blue" }, jsx = { "", "Teal" }, tsx = { "", "Teal" },
  json = { "", "Yellow" }, md = { "", "Blue" }, mdx = { "", "Blue" },
  html = { "", "Peach" }, css = { "", "Mauve" }, scss = { "", "Pink" },
  yml = { "", "Mauve" }, yaml = { "", "Mauve" }, toml = { "", "Mauve" },
  sh = { "", "Green" }, zsh = { "", "Green" }, fish = { "", "Green" },
  sql = { "", "Teal" }, png = { "", "Pink" }, jpg = { "", "Pink" },
  jpeg = { "", "Pink" }, svg = { "", "Pink" }, webp = { "", "Pink" },
  pdf = { "", "Red" }, zip = { "", "Peach" }, gz = { "", "Peach" },
}
local filenames = {
  Dockerfile = { "", "Blue" }, Makefile = { "", "Green" },
  Gemfile = icons.rb, [".gitignore"] = { "", "Peach" },
  [".gitattributes"] = { "", "Peach" }, [".gitmodules"] = { "", "Peach" },
  LICENSE = { "", "Yellow" },
}

function M.icon(node, expanded, icons_enabled)
  local name = node.name or vim.fs.basename(node.path)
  local item = node.link and { "", "Teal" }
    or node.directory and { expanded and "" or "", "Blue" }
    or filenames[name] or icons[(name:match("%.([^%.]+)$") or ""):lower()] or { "", "Muted" }
  local glyph = icons_enabled == false and (node.link and "@" or node.directory and (expanded and "D" or "d") or "f") or item[1]
  return glyph, "ExplorerIcon" .. item[2]
end

local badges = {
  { "conflict", "!", "Conflict" }, { "staged", "✓", "Staged" },
  { "modified", "M", "Modified" }, { "deleted", "D", "Deleted" },
  { "renamed", "R", "Renamed" }, { "copied", "C", "Renamed" },
  { "untracked", "?", "Untracked" },
}

function M.badges(status)
  local chunks = {}
  for _, item in ipairs(badges) do
    if status and status[item[1]] then
      chunks[#chunks + 1] = { " " .. item[2], "ExplorerGit" .. item[3] }
    end
  end
  return chunks
end

function M.name_highlight(status)
  for _, item in ipairs({ { "conflict", "Conflict" }, { "deleted", "Deleted" },
    { "modified", "Modified" }, { "untracked", "Untracked" },
    { "renamed", "Renamed" }, { "copied", "Renamed" }, { "staged", "Staged" } }) do
    if status and status[item[1]] then return "ExplorerGit" .. item[2] end
  end
  if status and status.ignored then return "ExplorerGitIgnored" end
end

function M.highlights()
  local colors = require("config.theme").palette()
  vim.api.nvim_set_hl(0, "ExplorerCurrentFile", { bg = colors.surface1 })
  vim.api.nvim_set_hl(0, "ExplorerBufferOpen", { fg = colors.sapphire })
  vim.api.nvim_set_hl(0, "ExplorerBufferModified", { fg = colors.peach })
  local palette = { Blue = colors.blue, Yellow = colors.yellow, Red = colors.red, Teal = colors.teal,
    Peach = colors.peach, Mauve = colors.mauve, Pink = colors.pink, Green = colors.green,
    Muted = vim.o.background == "light" and colors.overlay2 or colors.overlay1 }
  for name, color in pairs(palette) do vim.api.nvim_set_hl(0, "ExplorerIcon" .. name, { fg = color }) end
  for name, color in pairs({ Modified = "Yellow", Staged = "Green", Untracked = "Teal",
    Deleted = "Red", Renamed = "Peach", Conflict = "Red", Ignored = "Muted" }) do
    vim.api.nvim_set_hl(0, "ExplorerGit" .. name, { fg = palette[color], bold = name == "Conflict" })
  end
end

function M.current(view, enabled)
  api.nvim_buf_clear_namespace(view.buf, current_namespace, 0, -1)
  local row = view.positions[view.current]
  if row and not view.rows[row].directory and enabled then
    api.nvim_buf_set_extmark(view.buf, current_namespace, row - 1, 0, {
      line_hl_group = "ExplorerCurrentFile", priority = 120,
    })
  end
end

function M.read_buffers(view)
  local markers, real_root = {}, vim.uv.fs_realpath(view.root)
  local tracked = check_hidden_buffers and {} or nil
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then
      local file = api.nvim_buf_get_name(buf)
      local path = file ~= "" and navigation.under(view.root, file, real_root)
      if path then
        local modified = vim.bo[buf].modified
        markers[path] = modified and "modified" or markers[path] or "open"
        if tracked then tracked[#tracked + 1] = { buf = buf, modified = modified } end
      end
    end
  end
  view.markers, view.tracked = markers, tracked
end

local function update_badges(view, i, status)
  local row = view.rows[i]
  local chunks = M.badges(status)
  local marker = not row.directory and view.markers[row.path]
  if marker then
    chunks[#chunks + 1] = marker == "modified" and { " ●", "ExplorerBufferModified" } or { " ○", "ExplorerBufferOpen" }
  end
  if #chunks > 0 then
    row.badge_id = api.nvim_buf_set_extmark(view.buf, namespace, i - 1, 0, {
      id = row.badge_id, virt_text = chunks, virt_text_pos = "eol_right_align", hl_mode = "combine",
    })
  elseif row.badge_id then
    api.nvim_buf_del_extmark(view.buf, namespace, row.badge_id)
    row.badge_id = nil
  end
end

function M.refresh_buffers(view)
  local previous = view.markers
  M.read_buffers(view)
  local function update(path)
    local i = view.positions[path]
    if i then update_badges(view, i, git.status(view.git, path)) end
  end
  for path, marker in pairs(view.markers) do
    if previous[path] ~= marker then update(path) end
  end
  for path in pairs(previous) do
    if not view.markers[path] then update(path) end
  end
end

function M.check_buffers(view, limit)
  if not view.tracked then return end
  for _ = 1, math.min(limit, #view.tracked) do
    view.next_buffer = (view.next_buffer or 0) % #view.tracked + 1
    local item = view.tracked[view.next_buffer]
    if not api.nvim_buf_is_loaded(item.buf) or vim.bo[item.buf].modified ~= item.modified then
      M.refresh_buffers(view)
      return
    end
  end
end

function M.decorate(view)
  api.nvim_buf_clear_namespace(view.buf, namespace, 0, -1)
  for i, row in ipairs(view.rows) do
    local status = row.path and git.status(view.git, row.path)
    local highlight = M.name_highlight(status) or row.highlight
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
    row.badge_id = nil
    update_badges(view, i, status)
  end
end

return M
