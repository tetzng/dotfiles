# Terminal shortcuts

| Action | Ghostty and WezTerm | tmux | Zellij |
| --- | --- | --- | --- |
| Split to the right | Alt + backslash | Ctrl-Q then double quote | Ctrl-P then R |
| Split below | Alt + minus | Ctrl-Q then % | Ctrl-P then D |
| Move between panes | Cmd + Alt + arrow | Ctrl-Q then H, J, K or L | Alt + H, J, K or L |
| Shrink a Zellij pane | | | Alt + underscore or Ctrl-N then minus |

Use lowercase letters in the table. Press Ctrl-Q twice in tmux to send
Ctrl-Q to the application in the active pane. A single Ctrl-Q now reaches
Yazi in Zellij. Use Ctrl-Alt-Q to quit Zellij.

tmux uses `tmux-256color` where available and falls back to `screen-256color`.
WezTerm uses `xterm-256color`. The RGB rule also applies to other clients
with that TERM value. Check `infocmp "$TERM"` on remote hosts before relying on the same features
over SSH. In a new session, check pane splits, the prefix indicator, selection
copying and color output. Verify placement on each display when using WezTerm.

Run `psession` in fish to attach to a tmux session for the current Git
root or working directory. `psession zellij` does the same for Zellij.
Names include a path checksum to distinguish same-named worktrees.
Add `--pick` to choose an existing session with fzf. Inside tmux the
command switches the active client. Start Zellij outside a multiplexer.

In tmux vi copy mode, `y` also sends the selection to the macOS clipboard
when pbcopy is available. Fish titles show the abbreviated path, an SSH
indicator for remote shells and a simple executable name while a command
runs. Ghostty requests a desktop notification for commands that finish in
an unfocused pane after at least 30 seconds. This needs shell integration
and notification permission.
