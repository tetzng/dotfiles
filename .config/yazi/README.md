# File navigation

Run `y` in fish to keep the final directory when Yazi exits successfully.
The bindings below combine local overrides and Yazi's built-in shortcuts.

| Keys | Action |
| --- | --- |
| `gd`, `gD`, `gp`, `gt` | Go to Downloads, Desktop, development projects or the temporary directory. |
| `gG`, `gN` | Show or refresh Git status, or hide the line mode. |
| `gF` | Open the current directory in Finder. |
| `Ctrl-Enter` | Choose an opener for the selection. |
| `cc`, `cf` | Copy the absolute path or filename. |
| `cr` | Copy the first selection relative to its Git root on macOS. Outside a repository, copy the filename. |
| `,m`, `,s`, `,e`, `,c` | Sort by modification time, size, extension or creation time. Uppercase the second key to reverse the order. |
| `z`, `Z` | Search directories with zoxide or files with fzf. |

The relative copy helper follows the XDG configuration location. It keeps
spaces and shell metacharacters intact and does not append a newline.

## Git status

Press `gG` in a local working tree to take a snapshot of the current directory.
The [line mode](https://yazi-rs.github.io/docs/configuration/yazi/#linemode)
shows the index in the first column and the working tree in the second.
A dot means unchanged. For example, `M.` is staged, `.M` is unstaged and
`MM` has both kinds of changes. `??` marks untracked files and `**` marks
directories with changes below them. A renamed file appears at its
destination as added or untracked. Deleted paths have no row.

Git runs only on request. Refresh with `gG` after editing or moving to another
directory. Press `gN` to hide the column, or pick another line mode.
