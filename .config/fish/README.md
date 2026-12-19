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
| `jreview` | Pick from the last 100 jj ancestors by change ID, bookmark or description. Empty changes are labeled. |
| `jreview operations`, `jreview bookmarks` | Inspect a recent operation or list local and remote bookmarks. |
| `greview` | Pick a changed path and display both staged and working changes, including untracked files. |
| `greview log`, `greview stash` | Filter local history or stashes by subject, preview a patch and open the selected diff. |
| `ghlink FILE [FIRST [LAST]]` | Copy a GitHub permalink at local HEAD. Use `--print` to skip the macOS clipboard. Line numbers refer to the committed file. |
| `ghpick pr`, `ghpick issue`, `ghpick run` | Query GitHub and open one pull request, issue or Actions run in a browser. |

Discovery looks for Git and jj metadata up to four levels below the search
root. It skips dependency and build directories. The dashboard shows the
jj change ID from the last snapshot where available. Counts come from
Git status and the local upstream reference. A dash means no upstream
count is available. A question mark means a change count is unavailable.

Run `fish --no-config tests/fish/navigation_test.fish` with fd, fzf and Git
to exercise navigation in temporary repositories.

`ghlink` uses a GitHub origin and local objects. It never fetches. A link to an unpublished commit becomes usable after that commit reaches GitHub.

`jreview` reads the last snapshot and never snapshots new edits. Run `jj status`
first when you want jj to include current edits. Use `jj workspace add ../name`
to create a sibling workspace, then `wt` to switch back. In a Git-only project
use `git worktree add ../name`.

Run `fish --no-config tests/fish/review_test.fish` to check local diffs and
selection with real fzf, a temporary Git repository and a simulated GitHub CLI.
