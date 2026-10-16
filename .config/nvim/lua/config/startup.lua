-- Register lightweight entry points; feature modules load on first use.
local M = {}
local initialized = false

local function command(name, module, opts)
  vim.api.nvim_create_user_command(name, function(event)
    require("config." .. module).setup()
    -- setup replaces this entry point with the real command. Pass its single
    -- optional argument as data, preserving spaces, bang and command modifiers.
    vim.api.nvim_cmd({ cmd = name, args = event.args == "" and {} or { event.args },
      bang = event.bang, mods = event.smods }, {})
  end, opts)
end

function M.setup()
  if initialized then return end
  initialized = true
  for _, name in ipairs({ "SearchFiles", "SearchGrep" }) do
    command(name, "search", { nargs = "?", bang = true, complete = "dir",
      desc = "Search with preview (! includes ignored files)" })
  end
  command("Explorer", "explorer", { nargs = "?", complete = "dir",
    desc = "Toggle file explorer or open a directory" })
  command("ExplorerReveal", "explorer", { desc = "Reveal current file in explorer" })
  command("ExplorerRestore", "explorer", { desc = "Restore a file from Explorer trash" })
  command("ExplorerIconsToggle", "explorer", { desc = "Toggle Nerd Font explorer icons" })
  command("ExplorerGitToggle", "explorer", { desc = "Toggle saved Git status in Explorer" })
  command("MarkdownToggle", "markdown", { desc = "Toggle Markdown decoration in this buffer" })
  if require("config.preferences").initial("markdown").enabled then
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("ReaderLazyMarkdown", { clear = true }),
      pattern = "markdown", once = true,
      callback = function() require("config.markdown").setup() end,
    })
  end
end

return M
