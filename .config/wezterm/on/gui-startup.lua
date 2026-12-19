local wezterm = require("wezterm")

wezterm.on("gui-startup", function(cmd)
  local _tab, _pane, window = wezterm.mux.spawn_window(cmd or {})
  local active_screen = wezterm.gui.screens().active

  if active_screen.width > 3024 and active_screen.height > 1964 then
    local menu_bar_height = 24
    local half_width = math.floor(active_screen.width / 2)
    local half_height = math.floor((active_screen.height - menu_bar_height) / 2)
    local gui = window:gui_window()
    gui:set_inner_size(half_width, half_height)
    gui:set_position(active_screen.x + active_screen.width - half_width, active_screen.y + active_screen.height - half_height)
  else
    window:gui_window():maximize()
  end
end)
