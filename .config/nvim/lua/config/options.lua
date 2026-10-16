vim.g.mapleader = " "
vim.g.maplocalleader = " "

vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.markdown_recommended_style = 0

-- Keep bundled packages (netrw, matchit), but do not discover external ones.
vim.opt.packpath = { vim.env.VIMRUNTIME }
local site = vim.fn.stdpath("data") .. "/site"
vim.opt.runtimepath:remove(site)
vim.opt.runtimepath:remove(site .. "/after")

-- Opening a file must not load project configuration or write other buffers.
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

-- Keep ordinary editing and recovery available, including Git commit messages.
vim.opt.expandtab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 4
vim.opt.shiftround = true
vim.opt.fileencodings = { "ucs-bom", "utf-8", "euc-jp", "iso-2022-jp", "cp932", "sjis", "latin1" }
vim.opt.undofile = true
vim.opt.undolevels = 10000
