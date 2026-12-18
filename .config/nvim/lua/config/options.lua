vim.g.mapleader = " "
vim.g.maplocalleader = " "

vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.markdown_recommended_style = 0

vim.opt.packpath = { vim.env.VIMRUNTIME }
local site = vim.fn.stdpath("data") .. "/site"
vim.opt.runtimepath:remove(site)
vim.opt.runtimepath:remove(site .. "/after")

vim.opt.exrc = false
vim.opt.modeline = false
vim.opt.modelineexpr = false
vim.opt.autowrite = false
vim.opt.autowriteall = false
vim.opt.confirm = true

vim.opt.clipboard = "unnamedplus"
vim.opt.number = true
vim.opt.cursorline = true
vim.opt.wrap = false
vim.opt.scrolloff = 4
vim.opt.sidescrolloff = 8
vim.opt.cmdheight = 1
vim.opt.showmode = true
vim.opt.termguicolors = true
vim.opt.list = true
vim.opt.listchars = { tab = "> ", trail = "-", nbsp = "+" }

vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.grepprg = "rg --vimgrep --smart-case --no-config --color=never"
vim.opt.grepformat = "%f:%l:%c:%m"
vim.opt.wildmode = "longest:full,full"

vim.opt.splitbelow = true
vim.opt.splitright = true
vim.opt.splitkeep = "screen"

vim.opt.expandtab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 4
vim.opt.shiftround = true
vim.opt.fileencodings = { "ucs-bom", "utf-8", "euc-jp", "iso-2022-jp", "cp932", "sjis", "latin1" }
vim.opt.undofile = true
vim.opt.undolevels = 10000

if vim.g.neovide then
  vim.g.neovide_input_ime = true
  vim.g.neovide_opacity = 0.85
  vim.g.neovide_floating_corner_radius = 0.3
  vim.g.neovide_padding_top = 4
  vim.g.neovide_padding_bottom = 4
  vim.g.neovide_padding_right = 4
  vim.g.neovide_padding_left = 4
end
