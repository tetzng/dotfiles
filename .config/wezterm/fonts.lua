local wezterm = require("wezterm")

local M = {}

local function italic_font(weight)
  return wezterm.font_with_fallback({
    { family = "VictorMono Nerd Font", weight = weight, style = "Italic" },
    { family = "UDEV Gothic 35NFLG", weight = weight, style = "Italic" },
  })
end

M.font = wezterm.font_with_fallback({
  "UDEV Gothic 35NFLG",
  "FiraCode Nerd Font",
})
M.font_rules = {
  {
    intensity = "Bold",
    italic = true,
    font = italic_font("Bold"),
  },
  {
    intensity = "Half",
    italic = true,
    font = italic_font("DemiBold"),
  },
  {
    intensity = "Normal",
    italic = true,
    font = italic_font(),
  },
}
M.cell_width = 0.9
M.font_size = 16
M.line_height = 1.2

return M
