local M = {}
local api = vim.api
local initialized = false

local function search_command(name, mode)
  api.nvim_create_user_command(name, function(command)
    require("config.search")[mode]({ cwd = command.args, ignored = command.bang })
  end, { nargs = "?", bang = true, complete = "dir", desc = "Search with preview (! includes ignored files)" })
end

function M.setup()
  if initialized then return end
  initialized = true
  require("config.explorer.buffers").setup()
  api.nvim_create_autocmd("BufEnter", {
    group = api.nvim_create_augroup("ReaderVisits", { clear = true }),
    callback = function(event)
      if vim.bo[event.buf].buftype == "" then vim.b[event.buf].reader_visit = vim.uv.hrtime() end
    end,
  })

  search_command("SearchFiles", "files")
  search_command("SearchGrep", "grep")
  search_command("SearchLiteral", "literal")

  api.nvim_create_user_command("Explorer", function(command)
    local explorer = require("config.explorer")
    if command.args == "" then explorer.toggle() else explorer.open({ cwd = command.args }) end
  end, { nargs = "?", complete = "dir", desc = "Toggle file explorer or open a directory" })
  api.nvim_create_user_command("ExplorerReveal", function() require("config.explorer").reveal() end,
    { desc = "Reveal current file in explorer" })
  api.nvim_create_user_command("ExplorerRestore", function() require("config.explorer").restore() end,
    { desc = "Restore a file from Explorer trash" })
  api.nvim_create_user_command("ExplorerIconsToggle", function() require("config.explorer").toggle_icons() end,
    { desc = "Toggle Nerd Font explorer icons" })
  api.nvim_create_user_command("ExplorerGitToggle", function() require("config.explorer").toggle_git() end,
    { desc = "Toggle saved Git status in Explorer" })

  api.nvim_create_user_command("MarkdownToggle", function() require("config.markdown").toggle() end,
    { desc = "Toggle Markdown decoration in this buffer" })
  if require("config.preferences").initial("markdown").enabled then
    api.nvim_create_autocmd("FileType", {
      group = api.nvim_create_augroup("ReaderLazyMarkdown", { clear = true }),
      pattern = "markdown", once = true,
      callback = function() require("config.markdown").setup() end,
    })
  end
end

return M
