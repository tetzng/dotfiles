local function register(name, key, desc, action, opts)
  opts = opts or {}
  opts.desc = desc
  vim.api.nvim_create_user_command(name, action, opts)
  vim.keymap.set("n", "<leader>" .. key, "<Cmd>" .. name .. "<CR>", { desc = desc })
end

register("GitDiff", "gd", "Show saved file changes against the index or a revision", function(cmd)
  require("config.git.views").diff(cmd.args)
end, { nargs = "?" })
register("GitStaged", "gs", "Show staged file changes", function() require("config.git.views").staged() end)
register("GitHistory", "gh", "Browse file history", function() require("config.git.views").history() end)
register("GitBlame", "gb", "Show the commit behind this line", function() require("config.git.views").blame() end)
register("GitPermalink", "gy", "Copy a GitHub link to committed lines", function(cmd)
  require("config.git.views").permalink(cmd.line1, cmd.line2, vim.v.register)
end, { range = true })
vim.keymap.set("x", "<leader>gy", ":<C-u>'<,'>GitPermalink<CR>",
  { silent = true, desc = "Copy a GitHub link to selected lines" })

register("JjChanges", "jc", "Show local jj changes", function() require("config.git.views").jj(false) end)
register("JjOperations", "jo", "Show local jj operations", function() require("config.git.views").jj(true) end)

register("ScopeToggle", "us", "Toggle code scope and indentation guides", function() require("config.scope").toggle() end)
register("WhitespaceToggle", "uw", "Toggle whitespace markers", function() require("config.scope").whitespace() end)

register("MarkdownHeadings", "mt", "Jump to a Markdown heading", function() require("config.document").headings() end)
register("MarkdownOpen", "mo", "Open a project-local Markdown link", function() require("config.document").open_link() end)
register("ReaderSymbols", "fs", "Jump to a definition in this buffer", function() require("config.document").symbols() end)
