local M = {}
-- Small local glyph map. No devicons plugin, downloads or runtime scanning.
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
  local palette = { Blue = colors.blue, Yellow = colors.yellow, Red = colors.red, Teal = colors.teal,
    Peach = colors.peach, Mauve = colors.mauve, Pink = colors.pink, Green = colors.green,
    Muted = vim.o.background == "light" and colors.overlay2 or colors.overlay1 }
  for name, color in pairs(palette) do vim.api.nvim_set_hl(0, "ExplorerIcon" .. name, { fg = color }) end
  for name, color in pairs({ Modified = "Yellow", Staged = "Green", Untracked = "Teal",
    Deleted = "Red", Renamed = "Peach", Conflict = "Red", Ignored = "Muted" }) do
    vim.api.nvim_set_hl(0, "ExplorerGit" .. name, { fg = palette[color], bold = name == "Conflict" })
  end
end

return M
