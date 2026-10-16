---@class LazyPluginSpec
local M = {
  "nvim-treesitter/nvim-treesitter-textobjects",
  branch = "main",
  event = "BufReadPre",
  dependencies = {
    "nvim-treesitter/nvim-treesitter",
  },
  opts = {
    select = {
      lookahead = true,
      selection_modes = { ["@parameter.outer"] = "v", ["@function.outer"] = "V", ["@class.outer"] = "<c-v>" },
      include_surrounding_whitespace = true,
    },
    move = {
      set_jumps = true,
    },
  },
  config = function(_, opts)
    require("nvim-treesitter-textobjects").setup(opts)

    local select = function(query)
      return function() require("nvim-treesitter-textobjects.select").select_textobject(query, "textobjects") end
    end

    vim.keymap.set({ "x", "o" }, "af", select("@function.outer"), { desc = "Select outer function" })
    vim.keymap.set({ "x", "o" }, "if", select("@function.inner"), { desc = "Select inner function" })
    vim.keymap.set({ "x", "o" }, "ac", select("@class.outer"), { desc = "Select outer class" })
    vim.keymap.set({ "x", "o" }, "ic", select("@class.inner"), { desc = "Select inner class" })

    local move = function(method, query)
      return function() require("nvim-treesitter-textobjects.move")[method](query, "textobjects") end
    end

    vim.keymap.set({ "n", "x", "o" }, "]m", move("goto_next_start", "@function.outer"), { desc = "Next function start" })
    vim.keymap.set({ "n", "x", "o" }, "]]", move("goto_next_start", "@class.outer"), { desc = "Next class start" })
    vim.keymap.set({ "n", "x", "o" }, "]M", move("goto_next_end", "@function.outer"), { desc = "Next function end" })
    vim.keymap.set({ "n", "x", "o" }, "][", move("goto_next_end", "@class.outer"), { desc = "Next class end" })
    vim.keymap.set({ "n", "x", "o" }, "[m", move("goto_previous_start", "@function.outer"), { desc = "Previous function start" })
    vim.keymap.set({ "n", "x", "o" }, "[[", move("goto_previous_start", "@class.outer"), { desc = "Previous class start" })
    vim.keymap.set({ "n", "x", "o" }, "[M", move("goto_previous_end", "@function.outer"), { desc = "Previous function end" })
    vim.keymap.set({ "n", "x", "o" }, "[]", move("goto_previous_end", "@class.outer"), { desc = "Previous class end" })
  end,
}

return M
