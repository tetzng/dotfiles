-- Load only our own modules. The legacy snapshot is never loaded here.
require("config.options")
local settings = require("config.preferences").load()
require("config.theme").setup(settings.colors)
vim.cmd.colorscheme("catppuccin")
require("config.keymaps")
require("config.startup").setup()
require("config.git").setup(settings.git)
require("config.blame").setup(settings.blame)
require("config.statusline").setup(settings.statusline)
require("config.ui").setup(settings.ui)
require("config.info").setup()

if vim.g.neovide then
  vim.g.neovide_input_ime = true
  vim.g.neovide_opacity = 0.85
  vim.g.neovide_floating_corner_radius = 0.3
  vim.g.neovide_padding_top = 4
  vim.g.neovide_padding_bottom = 4
  vim.g.neovide_padding_right = 4
  vim.g.neovide_padding_left = 4
end
