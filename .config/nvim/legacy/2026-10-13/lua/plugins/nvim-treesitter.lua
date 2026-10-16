---@class LazyPluginSpec
local languages = {
  "dockerfile",
  "fish",
  "gitignore",
  "go",
  "gomod",
  "gowork",
  "gosum",
  "graphql",
  "html",
  "javascript",
  "jsdoc",
  "json",
  "lua",
  "make",
  "markdown",
  "markdown_inline",
  "python",
  "ruby",
  "rust",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "yaml",
  "git_config",
  "gitcommit",
  "git_rebase",
  "gitattributes",
}

local function prefer_homebrew_tree_sitter_cli()
  local homebrew_tree_sitter = "/opt/homebrew/bin/tree-sitter"
  if vim.fn.executable(homebrew_tree_sitter) == 1 then
    vim.env.PATH = "/opt/homebrew/bin:" .. vim.env.PATH
  end
end

local M = {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  lazy = false,
  build = function()
    prefer_homebrew_tree_sitter_cli()
    require("nvim-treesitter").install(languages):wait(300000)
  end,
  config = function()
    prefer_homebrew_tree_sitter_cli()
    require("nvim-treesitter").setup()

    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("user_treesitter_start", { clear = true }),
      callback = function(args) pcall(vim.treesitter.start, args.buf) end,
    })
  end,
}

return M
