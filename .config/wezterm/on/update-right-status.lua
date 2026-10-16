local wezterm = require("wezterm")

wezterm.on("update-right-status", function(window, pane)
  local process_name = pane:get_foreground_process_name() or ""
  local padding = process_name:find("nvim") and 0 or 8
  local overrides = window:get_config_overrides() or {}
  local current_padding = overrides.window_padding or {}

  -- Setting overrides reloads the config, so only update when padding changes.
  if current_padding.left == padding
      and current_padding.right == padding
      and current_padding.top == padding
      and current_padding.bottom == padding then
    return
  end

  overrides.window_padding = { left = padding, right = padding, top = padding, bottom = padding }
  window:set_config_overrides(overrides)
end)
