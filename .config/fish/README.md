# Navigating from fish

| Command | Behavior |
| --- | --- |
| `p` | Pick a project under `~/dev` with a directory preview. Set `DOTFILES_DEV_ROOT` to change the search root. |
| `wt` | Pick a registered jj workspace or Git worktree. |
| `repos` | Select from a local status table. Use `--list` to print or `--fetch` to explicitly contact configured remotes. |
| `root`, `up`, `cd -` | Go to the repository root, choose an ancestor or return to the previous directory. |
| `recent` | Choose from zoxide history with a preview. |
| `y` | Run Yazi and adopt its final directory on successful exit. |
| `paths`, `whichall go`, `abbrs` | Inspect PATH order, command resolution or fish abbreviations. |

Discovery looks for Git and jj metadata up to four levels below the search
root. It skips dependency and build directories. The dashboard shows the
jj change ID from the last snapshot where available. Counts come from
Git status and the local upstream reference. A dash means no upstream
count is available. A question mark means a change count is unavailable.

Run `fish --no-config tests/fish/navigation_test.fish` with fd, fzf and Git
to exercise navigation in temporary repositories.
