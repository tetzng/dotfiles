# My Dotfiles

Personal configuration for macOS.

## Environment

- Shells: [zsh](https://www.zsh.org/) and [fish](https://github.com/fish-shell/fish-shell)
- Editor: [Neovim](https://github.com/neovim/neovim)
- Terminal: [Ghostty](https://ghostty.org/)
- Font: [UDEV Gothic](https://github.com/yuru7/udev-gothic)
- Runtime manager: [mise](https://github.com/jdx/mise)
- Package manager: [Homebrew](https://github.com/Homebrew/brew)

## Configuration

- [Neovim](.config/nvim/README.md): search, previews, Explorer, and Git information.
- [Shell prompt](.config/prompt/README.md): native fish/zsh prompts with a shared Go helper.
- [fish themes](.config/fish/themes/README.md): Catppuccin themes maintained in this repository.

## Shells

zsh uses standard completion and history, plus the installed fzf CLI's integration.
fish uses built-in hybrid key bindings, with Atuin and zoxide enabled.
Both shells use mise at `~/.local/bin/mise` and the terminal's ANSI palette.
Open a new shell after changing prompt integrations.

`update_all` updates Homebrew, Rust, tldr, GitHub CLI extensions, mise, and fish
completions. Run `update_all --help` for section selection and cleanup options.

## Checks

Run from the repository root:

```sh
fish --no-config tests/fish/config_test.fish
fish --no-config tests/fish/update_all_test.fish
(cd .config/prompt && go test ./...)
sh .config/nvim/tests/run.sh
```
