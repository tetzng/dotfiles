-- Edit initial preferences here, then restart Neovim.
-- Omitted fields use defaults. Commands only change the current session.
-- See README.md for scopes, ranges and color names.
---@type ReaderSettings
return {
  explorer = {
    icons = true,
    show_hidden = true,
    width = 34,
    git = { enabled = true, show_ignored = true, poll_interval_ms = 3000 },
  },
  git = { enabled = true, poll_interval_ms = 2500 },
  blame = { enabled = true, delay_ms = 400 },
  markdown = { enabled = true },
  ui = { enabled = true },
  statusline = { enabled = true },
  colors = {
    dark = {}, -- Example: blue = "#89b4fa", overlay1 = "#7f849c"
    light = {},
  },
}
