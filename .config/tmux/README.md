# Terminal shortcuts

| Action | Ghostty and WezTerm | tmux | Zellij |
| --- | --- | --- | --- |
| Split to the right | Alt + backslash | Ctrl-Q then double quote | Ctrl-P then R |
| Split below | Alt + minus | Ctrl-Q then % | Ctrl-P then D |
| Move between panes | Use the terminal's native bindings | Ctrl-Q then H, J, K or L | Alt + H, J, K or L |
| Shrink a Zellij pane | | | Alt + underscore or Ctrl-N then minus |

Use lowercase letters in the table. Press Ctrl-Q twice in tmux to send
Ctrl-Q to the application in the active pane. A single Ctrl-Q now reaches
Yazi in Zellij. Use Ctrl-Alt-Q to quit Zellij.

tmux uses `tmux-256color` where available and falls back to `screen-256color`.
WezTerm uses `xterm-256color`. The RGB rule also applies to other clients
with that TERM value. Check `infocmp "$TERM"` on remote hosts before relying on the same features
over SSH. In a new session, check pane splits, the prefix indicator, selection
copying and color output. Verify placement on each display when using WezTerm.
