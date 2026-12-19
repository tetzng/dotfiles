# Neovim

A plugin-free setup for browsing, searching, and everyday editing.
It uses Neovim's bundled runtime, Catppuccin, and explicit local Lua modules.

## Requirements

- Neovim 0.12 or later.
- `rg` and `fzf` for search; `bat` is optional for highlighted previews.
- Git for change indicators, blame, diffs, and history.
- `jq` for the optional JSON preview.
- A Nerd Font for Explorer icons, or `:ExplorerIconsToggle` for plain labels.

## Keys and commands

The leader key is Space.

| Key or command | Action |
| --- | --- |
| Ctrl-p / `:SearchFiles` | Find files with a preview |
| Space ff / `:SearchGrep` | Search file contents |
| Space e / `:Explorer` | Toggle the file tree and reveal the active file on open |
| Space E / `:ExplorerReveal` | Reveal the current file |
| `]c` / `[c` | Jump to the next / previous change |
| Space gp / `:GitPreview` | Preview nearby changes |
| Space gd / `:GitDiff` | Show all unstaged changes in the saved file |
| `:GitDiff main` | Compare the saved file with a local revision |
| Space gs / `:GitStaged` | Show staged changes in this file |
| Space gh / `:GitHistory` | Pick a commit and read the file at that point |
| Space gb / `:GitBlame` | Read the author, date, and message for the current line |
| Space gy / `:GitPermalink` | Copy a GitHub link to the current line or Visual selection |
| `:GitBlameToggle` | Toggle current-line blame |
| Space mt / `:MarkdownHeadings` | Jump to a Markdown heading |
| Space mo / `:MarkdownOpen` | Follow a local Markdown link under the cursor |
| Space fs / `:ReaderSymbols` | Pick a function, method, or class in this buffer |
| `:MarkdownToggle` | Toggle decoration in the current buffer |
| `:DiffDisk` | Compare the current text with the saved file |
| `:JsonPreview` | Preview formatted JSON, including unsaved edits |
| `:RelativeNumberToggle` | Toggle relative line numbers in this window |
| `:ReadingToggle` | Toggle a simplified reading view |
| `:ReaderInfo` | Inspect effective settings and feature status |
| `:checkhealth config` | Check dependencies and configuration |

Search starts at the current file's Git root, or the working directory.
An optional directory argument changes the scope; `!` includes ignored files.
In search, Enter opens a result, Tab selects multiple results, Ctrl-q sends
results to quickfix, and Esc closes the window. Previews use saved file contents.

## Search and navigation

| Key or command | Action |
| --- | --- |
| Space ff / `:SearchGrep` | Search with a regular expression |
| Space fF / `:SearchLiteral` | Search for literal text |
| `:SearchExtension lua` | Restrict a text search to one extension. Use `!` to include ignored files. |
| `:SearchNotes [directory]` | Find TODO, FIXME and NOTE markers in saved text |
| Alt-i / Alt-r | Toggle ignored files in file or text search / switch between regex and literal text |
| Space fw | Start a literal search with the current word or Visual selection |
| Space fp | Reopen the last nonempty query with its original scope and mode |
| Space fc | Find staged, unstaged and untracked files in the Git worktree |
| Space fr | Find recent files from this session and Neovim history |
| Space fb / Space bm | List all / modified buffers, most recently used first |
| Space fl | Find a line in the current buffer, including unsaved edits |
| Space q | Open or close the quickfix list |
| `]q` / `[q` | Use Neovim's next / previous quickfix entry |
| Space bd | Close the current buffer and keep its splits open |
| Space bo | Close other unmodified file buffers |
| Space wz | Maximize the window or restore the previous split sizes in this tab |

Both text searches use smart case. Edit the query in the picker to refine it.
The dot ● marks files with unsaved edits when a disk search starts. The
search itself uses saved content. Alt-i and Alt-r keep the current query
and scope. Space fp restores the last search, including its extension.
In Explorer, Space sf finds files and Space sg searches text under the
selected folder or the parent of a selected file. Ctrl-p and Space ff
still search the entire tree. On macOS, gF reveals the selection in Finder.

Enter and Esc keep the query for this Neovim session. Esc leaves the file and
quickfix list unchanged. The picker skips text results if the file changed
on disk or the matched lines differ in a loaded buffer. Use Space fl to search
unsaved text, or Space fp to refresh the query after saving.

Space fc shows the two Git status columns and opens the destination of a rename.
Modify/delete conflicts appear when the working file is present. The picker
skips files that disappear before selection.

Space fr combines the 100 most recently visited files in this session, including
closed files, with Neovim history. It excludes missing paths and common sensitive
names such as `.env`, `.ssh` and private keys. Space fi and Space fj apply the same checks. Explicit file and buffer searches can still show these paths.

Buffer pickers show `[+]` for unsaved changes and reuse the selected buffer.
Their previews show saved content. Space fl previews a snapshot of the current text
and discards it on close. It accepts up to 100,000 lines and 8 MiB of text.

Reopening a file restores the last cursor mark when available. An explicit
line number or search result takes precedence. Space bd and Space bo leave
modified and pinned buffers open. If splits have changed since zooming,
Space wz discards the saved sizes and leaves the new layout intact.

## Pins, jumps and project sessions

Use `:ReaderPin` to pin or unpin the current file. Space fi searches up
to 200 pins in this project and Space fj searches this window's jump list.
Both pickers preview saved text. Jump entries retain the line and column.

Use `:ReaderSessionSave` to save this tab's split layout, active window
and cursor positions for up to 20 existing project files. The project is
the Git root or, outside Git, the current directory when it contains the
file. Special buffers, sensitive paths and files outside the project are
skipped. Save edits separately. `:ReaderSessionRestore` opens a new tab
with the same split directions and reuses loaded buffers. It leaves the
current tab intact if a required path has disappeared or changed targets.
Split sizes follow the available screen space.

Pins and layouts live under `stdpath("state")/reader-projects` as JSON.
Nothing is restored automatically. No buffer contents are written there.

## File handling

Persistent undo stays off for common sensitive names, including credentials,
private keys and symlinks to those paths. In-memory undo still works.
Existing undo files are left in place. This name-based check does not inspect
file contents or protect other history.

Files over 1 MiB or 20,000 lines open without syntax highlighting, Tree-sitter,
Git signs or blame. Markdown uses lower limits of 512 KiB and 5,000 lines
and skips decoration above either limit. You can still edit and save normally.

When the cursor is idle in Normal mode, Neovim checks the current unmodified
file for external changes if `autoread` is enabled. Use `:DiffDisk` to compare edits
with disk. It compares decoded text and skips large buffers and files over 1 MiB.

`:JsonPreview` sends a snapshot of the buffer to local `jq`. Input and output
are limited to 8 MiB each. Both preview commands open a read-only split.
Use `q` or Esc to close it. Neither command writes the source file.

The statusline shows a repository-relative path when possible, plus the
line, column and progress through the buffer. It highlights read-only files
and macro recording. Non-UTF-8 encodings, CRLF endings and large buffer sizes
appear when relevant. Narrow windows favor the filename and unsaved state.

## Reading

Markdown and plain text wrap at word boundaries by default, except in large
buffers. The cursor line follows the active editor. Relative numbers switch
to absolute numbers in Insert mode.

Use `:ReadingToggle` to wrap text and hide line numbers, signs and whitespace
markers. Run it again to restore the previous window options. Leaving the
buffer also restores them.

In normal editing windows, `n`, `N`, Ctrl-d and Ctrl-u center the cursor after
moving. Esc clears search highlighting and yanked text flashes briefly.

## Explorer

Space e opens the tree and focuses the current file. Space E reveals it again.
While the tree is open, it follows the active editor across searches, buffers
and splits without taking focus. The current file has a background highlight
even when the tree cursor is elsewhere. Each tab can have its own tree.

Press `?` for item details and available actions. Use `.` to toggle hidden files
and `R` to refresh. Revealing a file respects the hidden-file toggle. Ignored
files remain visible and Git marks reflect saved files.

Explorer checks up to 16 expanded directories in the active tab every 700 ms
for external creates and deletes. It reads directory listings when metadata
changes and leaves editing buffers untouched. Large trees may take several
checks to update. Press `R` for an immediate refresh.

An open circle (○) marks a loaded file, including a hidden editor buffer.
A filled circle (●) marks unsaved edits. These markers are independent of
Git, so saving can change ● to ○ while the Git modification mark stays.

Each tab remembers the root, pin, expanded folders and hidden-file setting
when you close and reopen the tree. A pinned root stays in place when you
edit files elsewhere. Use `:Explorer {directory}` to choose a root directly.

| Tree key | Action |
| --- | --- |
| Enter / `l` / `h` | Open or toggle / expand / collapse or go to parent |
| Ctrl-v / Ctrl-x / Ctrl-t | Open in a vertical split / horizontal split / new tab |
| `zM` / `zC` | Collapse all folders / keep the active file's ancestors open |
| `g.` / `-` | Use the selected directory as root / move the root up |
| `P` | Pin or unpin the root |
| Space ca / Space cr / Space cn | Copy absolute path / path relative to root / basename |
| gK | Combine expanded, single-child directories. Actions target the last directory shown. Toggle again to select a parent. |
| gC / gI | Show only Git changes / hide ignored paths. Repeat to restore the previous view. |
| g/ | Filter filenames by literal text. Directories stay navigable. Clear the input to reset. |
| Space p | Preview up to 32 KiB of saved text. Move the cursor or press Space p again to close. |

Path copies use the current text register and leave the file clipboard intact.
`a` / `A` creates a file / directory, `r` renames, `m` moves, and `y` / `x` / `p`
copies / cuts / pastes. Operations preserve unsaved buffers and reject conflicts.
`d` asks for confirmation before moving an item to Neovim's
`stdpath('data')/explorer-trash`; `u` or `:ExplorerRestore` restores it.
Moves and trash operations require the same filesystem.

## Git inspection

Signs and Space gp compare the current buffer with the index, including unsaved
edits. Space gd compares the index with the file on disk. `:GitDiff {ref}`
accepts a local branch, tag, or commit. Space gs compares HEAD with the index.
Periodic and focus-triggered Git sign refreshes cover the active tab.
Returning to a tab refreshes its visible buffers, including other splits.

Space gh lists up to 100 commits and follows renames detected by Git.
Space gb works on saved, attributable lines, even with inline blame disabled.
Press `q` or Esc to close a read-only view. Git output is limited to 1 MiB
per command and views to 20,000 lines. Saved-file diffs skip files with Git
filters or working-tree encoding conversions. These commands never fetch,
stage, reset, or commit changes.

Space gy copies a link pinned to the full local HEAD commit using the GitHub
SSH or HTTPS URL of `origin`. The link omits credentials. It uses the current
text register and supports a line range such as `:2,5GitPermalink`.
Saved lines can move if they still map to one contiguous range in HEAD.
Unsaved changes, new lines, and ambiguous ranges leave the register untouched.
The command does not check whether the commit has been pushed.

Use `:GitHunks` for a quickfix list of the most recently computed
index-to-buffer changes in loaded, listed files in this repository.
Neovim checks the cached hunks against the current index in a single
asynchronous Git call. It skips stale positions and staged snapshots.
Revisit an inactive buffer to pick up new changes to its index entry.
Once the result count appears, start with `:cfirst`,
move with ]q and [q, and use Space q to inspect or close the list.
Use ]x and [x to jump between conflict markers and highlight them
until you leave the window.

Space jc (`:JjChanges`) and Space jo (`:JjOperations`) show up to 100 recent
ancestors or operations. Pick a row to inspect the change or operation.
Both commands require jj and use the last local snapshot. Run `jj status`
in the shell first to include newer edits.

## Document navigation

Space mt lists headings marked with hashes or underlines. Space mo follows
inline links such as `[Setup](../guide.md#setup)` and simple heading anchors.
Both commands ignore fenced code. Links resolve relative to the document and
stay within the Git root, including when following symbolic links. Outside Git,
the working directory sets the boundary if it contains the document.
Otherwise the boundary is the document's directory.

Space fs uses the available Tree-sitter parser to find named definitions,
including Lua methods and C structures. Results depend on the language grammar.
These commands inspect unsaved text up to 5,000 lines and 512 KiB. If a parser
is unavailable, editing and saving still work. The reader installs no parsers.

Space us (`:ScopeToggle`) shows the file path, surrounding declarations and
indent guides. The closest declaration is highlighted. It uses the same
Tree-sitter parser and size limits as the symbol picker. Space uw
(`:WhitespaceToggle`) highlights full-width spaces and trailing whitespace
outside Insert and Replace mode. Both are opt-in for the current view.
They stop when you leave it or create a window, so a split starts with
the original display options.

## Settings

Edit [settings.lua](lua/config/settings.lua) for feature toggles, Explorer layout,
Git timing, and color overrides. Restart Neovim and use `:ReaderInfo` to check
the result. Omitted fields use their defaults. If validation fails, Neovim
reports the invalid key and starts with the default settings.

`:ReaderInfo` shows the most recent duration across this session for Git
signs, line blame, Explorer Git status and Markdown parsing and decoration
building. Timings include asynchronous waits and exclude debounce delays.
A dash means no completed measurement yet. Press `r` to refresh the report.

| Other changes | File |
| --- | --- |
| Editor options, leader key, and Neovide appearance | [options.lua](lua/config/options.lua) |
| Navigation, editing, search, and Explorer shortcuts | [keymaps.lua](lua/config/keymaps.lua) |
| Git inspection and document navigation shortcuts | [reader.lua](lua/config/reader.lua) |
| Git hunk navigation and preview shortcuts | [git.lua](lua/config/git.lua) |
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

The `explorer.follow` settings are booleans. `enabled` controls automatic
navigation, `auto_expand` opens ancestors, `highlight_current` marks the active
file and `change_root` follows files outside the tree. These default to true.
Set `auto_collapse` to true to close folders opened by follow when you move
away. Manually expanded folders stay open. Explicit reveal also works when
automatic navigation or expansion is disabled.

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
