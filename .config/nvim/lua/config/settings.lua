---@type ReaderSettings
return {
  explorer = {
    icons = true,
    show_hidden = true,
    width = 34,
    follow = {
      enabled = true,
      auto_expand = true,
      auto_collapse = false,
      highlight_current = true,
      change_root = true,
    },
    git = { enabled = true, show_ignored = true, poll_interval_ms = 3000 },
  },
  git = { enabled = true, poll_interval_ms = 2500 },
  blame = { enabled = true, delay_ms = 400 },
  markdown = { enabled = true },
  ui = { enabled = true },
  statusline = { enabled = true },
  colors = {
    dark = {},
    light = {},
  },
}
