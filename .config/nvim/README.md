# Neovim

A plugin-free setup for browsing, searching, and everyday editing.
It uses Neovim's bundled runtime, Catppuccin, and explicit local Lua modules.

## Requirements

- Neovim 0.12 or later.
- `rg` and `fzf` for search; `bat` is optional for highlighted previews.
- Git for change indicators and blame.
- A Nerd Font for Explorer icons, or `:ExplorerIconsToggle` for plain labels.

## Keys and commands

The leader key is Space.

| Key or command | Action |
| --- | --- |
| Ctrl-p / `:SearchFiles` | Find files with a preview |
| Space ff / `:SearchGrep` | Search file contents |
| Space e / `:Explorer` | Toggle the file tree |
| Space E / `:ExplorerReveal` | Reveal the current file |
| `]c` / `[c` | Jump to the next / previous change |
| Space gp / `:GitPreview` | Preview nearby changes |
| `:GitBlameToggle` | Toggle current-line blame |
| `:MarkdownToggle` | Toggle decoration in the current buffer |
| `:ReaderInfo` | Inspect effective settings and feature status |
| `:checkhealth config` | Check dependencies and configuration |

Search starts at the current file's Git root, or the working directory.
An optional directory argument changes the scope; `!` includes ignored files.
In search, Enter opens a result, Tab selects multiple results, Ctrl-q sends
results to quickfix, and Esc closes the window. Previews use saved file contents.

## Explorer

Press `?` for item details and available actions. Use `.` to toggle hidden files
and `R` to refresh. Ignored files remain visible; Git marks reflect saved files.

`a` / `A` creates a file / directory, `r` renames, `m` moves, and `y` / `x` / `p`
copies / cuts / pastes. Operations preserve unsaved buffers and reject conflicts.
`d` asks for confirmation before moving an item to Neovim's
`stdpath('data')/explorer-trash`; `u` or `:ExplorerRestore` restores it.
Moves and trash operations require the same filesystem.

Git line signs compare the current buffer with the index. Blame is shown for
saved, attributable lines. These views do not stage, reset, or commit changes.

## Settings

Edit [settings.lua](lua/config/settings.lua) for feature toggles, Explorer layout,
Git timing, and color overrides. Restart Neovim and use `:ReaderInfo` to check
the result. Omitted fields use their defaults. If validation fails, Neovim
reports the invalid key and starts with the default settings.

| Other changes | File |
| --- | --- |
| Editor options, leader key, and Neovide appearance | [options.lua](lua/config/options.lua) |
| Navigation, editing, search, and Explorer shortcuts | [keymaps.lua](lua/config/keymaps.lua) |
| Git navigation and preview shortcuts | [git.lua](lua/config/git.lua) |
| Commands that load search, Explorer, or Markdown on demand | [startup.lua](lua/config/startup.lua) |
| Color palettes and highlight updates | [theme.lua](lua/config/theme.lua) |
| Defaults and validation rules | [preferences.lua](lua/config/preferences.lua) |

### Values and limits

| Setting | Default | Accepted range |
| --- | --- | --- |
| `explorer.width` | 34 columns | 20–120 |
| `explorer.git.poll_interval_ms` | 3000 ms | 500–60000 |
| `git.poll_interval_ms` | 2500 ms | 500–60000 |
| `blame.delay_ms` | 400 ms | 100–5000 |

`colors.dark` and `colors.light` accept `#RRGGBB` overrides such as `blue` or `text`.
See [types.lua](lua/config/types.lua) for all settings and color names.

Toggles affect the current session. `:MarkdownToggle` applies to one buffer;
Explorer's `.` applies to one tree. Git, blame, statusline, UI, Explorer icons,
and Explorer Git toggles apply globally. Use `:GitToggle`, `:StatuslineToggle`,
`:ExplorerIconsToggle`, or `:ExplorerGitToggle` as needed.

The bundled ui2 interface is experimental. `:UIToggle` switches back to the
standard command-line and message display.

## Tests

Run from the repository root:

```sh
sh .config/nvim/tests/run.sh
sh .config/nvim/tests/run.sh search  # Run one suite
```

The runner copies the active configuration into temporary XDG directories.
Search uses installed CLI tools; file operations and Git checks use test fixtures.
