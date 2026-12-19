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
