# Shell prompt

Native fish and zsh prompts with a shared Go helper for macOS.
Requires Go 1.22+ to build; the binary uses no external libraries or Python runtime.

## Display

- Shortened paths, Git branch and status, upstream divergence, and stash count.
- Detected Node.js, Python, Ruby, Go, and Rust versions, plus Python virtualenvs.
- Command duration, exit-status colors, vi-mode feedback, and background jobs.
- Low battery, SSH/user information, and a read-only directory indicator.

The prompt uses two lines and the terminal's ANSI palette, with no leading blank line.
Insert mode shows `❯`; normal mode shows `❮`. Runtime versions appear only when
the current directory or environment indicates a matching project.

## Behavior

Data refreshes after commands; mode changes reuse the cached result.
The helper reads local Git state and runs installed tools without fetching
history or installing runtimes. Failed optional checks omit their fields.
An incomplete Git check shows `[Git ?]`; an unavailable helper leaves a basic prompt.

External commands have a 500 ms individual timeout within an 800 ms shared budget.
OS-level filesystem access is outside that timeout.

## Build and test

Run from the repository root:

```sh
sh .config/prompt/build.sh
(cd .config/prompt && go test ./...)
fish --no-config tests/fish/config_test.fish
```

The build replaces `bin/dotfiles-prompt` atomically; binaries stay untracked.
Open a new shell after applying changes. Shell startup never builds or downloads tools.
Tests use temporary homes, Git repositories, and real fish/zsh terminals.
