---@class LazyPluginSpec
local M = {
  "mason-org/mason-lspconfig.nvim",
  event = { "BufReadPre", "BufNewFile" },
  dependencies = {
    "williamboman/mason.nvim",
    "neovim/nvim-lspconfig",
    "folke/lazydev.nvim",
    -- "folke/neoconf.nvim",
    "b0o/schemastore.nvim",
    "saghen/blink.cmp",
  },
  ---@type MasonLspconfigSettings
  opts = {
    ensure_installed = {
      "buf_ls",
      "codebook",
      "copilot",
      "docker_compose_language_service",
      "docker_language_server",
      "efm",
      "eslint",
      "fish_lsp",
      "gh_actions_ls",
      "gopls",
      "jsonls",
      "lua_ls",
      "stimulus_ls",
      "stylelint_lsp",
      "tailwindcss",
      "terraformls",
      "tflint",
      "tombi",
      "tsp_server",
      "yamlls",
    },
    automatic_enable = true,
    automatic_installation = false,
  },
  config = function(_, opts)
    local lspconfig = require('lspconfig')
    local configs = require('lspconfig.configs')

    if not configs.version_lsp then
      configs.version_lsp = {
        default_config = {
          cmd = { 'version-lsp' },
          filetypes = { 'json', 'jsonc', 'toml', 'gomod', 'yaml' },
          root_dir = function(fname)
            return vim.fs.dirname(vim.fs.find('.git', { path = fname, upward = true })[1])
          end,
          settings = {},
        },
      }
    end

    lspconfig.version_lsp.setup({
      settings = {
        ["version-lsp"] = {
          cache = {
            refreshInterval = 86400000, -- 24 hours (milliseconds)
          },
          registries = {
            npm = { enabled = true },
            crates = { enabled = true },
            goProxy = { enabled = true },
            pypi = { enabled = true },
            github = { enabled = true },
            pnpmCatalog = { enabled = true },
            jsr = { enabled = true },
          },
          ignorePrerelease = true, -- Ignore prerelease versions (default: true)
        },
      },
    })

    require("mason").setup()
    require("mason-lspconfig").setup(opts)

    vim.lsp.config("*", { capabilities = require("blink.cmp").get_lsp_capabilities() })
  end,
}

return M
