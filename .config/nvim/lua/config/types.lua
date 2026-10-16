---@meta
-- Documentation for LuaLS and readers; this file is not executed at startup.

---@class ReaderExplorerGitOptions
---@field enabled? boolean
---@field show_ignored? boolean
---@field poll_interval_ms? integer 500..60000 milliseconds.

---@class ReaderExplorerOptions
---@field icons? boolean Nerd Font glyphs, or ASCII fallbacks when false.
---@field show_hidden? boolean Initial state of each new tree.
---@field width? integer 20..120 columns, capped to fit the terminal.
---@field git? ReaderExplorerGitOptions

---@class ReaderGitOptions
---@field enabled? boolean Index-to-buffer signs; independent of blame and Explorer.
---@field poll_interval_ms? integer 500..60000 milliseconds.

---@class ReaderBlameOptions
---@field enabled? boolean
---@field delay_ms? integer 100..5000 milliseconds.

---@class ReaderFeatureOptions
---@field enabled? boolean

---@class ReaderColorOverrides
---@field rosewater? string
---@field flamingo? string
---@field pink? string
---@field mauve? string
---@field red? string
---@field maroon? string
---@field peach? string
---@field yellow? string
---@field green? string
---@field teal? string
---@field sky? string
---@field sapphire? string
---@field blue? string
---@field lavender? string
---@field text? string
---@field subtext1? string
---@field subtext0? string
---@field overlay2? string
---@field overlay1? string
---@field overlay0? string
---@field surface2? string
---@field surface1? string
---@field surface0? string
---@field base? string
---@field mantle? string
---@field crust? string

---@class ReaderColorsOptions
---@field dark? ReaderColorOverrides Six-digit hex colors for custom decorations.
---@field light? ReaderColorOverrides

---@class ReaderSettings
---@field explorer? ReaderExplorerOptions
---@field git? ReaderGitOptions
---@field blame? ReaderBlameOptions
---@field markdown? ReaderFeatureOptions
---@field ui? ReaderFeatureOptions
---@field statusline? ReaderFeatureOptions
---@field colors? ReaderColorsOptions
