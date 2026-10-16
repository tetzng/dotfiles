---@class LazyPluginSpec
return {
  "saghen/blink.cmp",
  version = "1.*",
  event = { "InsertEnter", "CmdlineEnter" },
  dependencies = {
    "rafamadriz/friendly-snippets",
    {
      "saghen/blink.cmp",
      dependencies = {
        "fang2hou/blink-copilot",
        {
          "folke/lazydev.nvim",
          ft = "lua",
          opts = {
            library = {
              { path = "${3rd}/luv/library", words = { "vim%.uv" } },
            },
          },
        },
      },
      opts = {
        sources = {
          default = { "lazydev", "lsp", "path", "snippets", "buffer", "copilot" },
          providers = {
            copilot = {
              name = "copilot",
              module = "blink-copilot",
              async = true,
            },
            lazydev = {
              name = "LazyDev",
              module = "lazydev.integrations.blink",
              score_offset = 100,
            },
          },
        },
      },
    }
  },

  ---@module 'blink.cmp'
  ---@type blink.cmp.Config
  opts = {
    keymap = {
      preset = "default",
      ["<C-space>"] = false,
      ["<C-/>"] = { "show", "show_documentation", "hide_documentation" },
      ["<Tab>"] = {
        "snippet_forward",
        function()
          local ok, sidekick = pcall(require, "sidekick")
          if ok and sidekick.nes_jump_or_apply() then
            return true
          end
          if vim.lsp.inline_completion and vim.lsp.inline_completion.get() then
            return true
          end
        end,
        "fallback",
      },
    },
    appearance = {
      use_nvim_cmp_as_default = true,
      nerd_font_variant = "mono",
    },
    sources = {
      default = { "lsp", "path", "snippets", "buffer" },
    },
  },
  opts_extend = { "sources.default" },
}
