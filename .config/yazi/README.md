# File navigation

Run `y` in fish to keep the final directory when Yazi exits successfully.
The bindings below combine local overrides and Yazi's built-in shortcuts.

| Keys | Action |
| --- | --- |
| `gd`, `gD`, `gp`, `gt` | Go to Downloads, Desktop, development projects or the temporary directory. |
| `gF` | Open the current directory in Finder. |
| `Ctrl-Enter` | Choose an opener for the selection. |
| `cc`, `cf` | Copy the absolute path or filename. |
| `cr` | Copy the first selection relative to its Git root on macOS. Outside a repository, copy the filename. |
| `,m`, `,s`, `,e`, `,c` | Sort by modification time, size, extension or creation time. Uppercase the second key to reverse the order. |
| `z`, `Z` | Search directories with zoxide or files with fzf. |

The relative copy helper follows the XDG configuration location. It keeps
spaces and shell metacharacters intact and does not append a newline.
