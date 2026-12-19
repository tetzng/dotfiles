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

## Shells

zsh uses standard completion and history, plus the installed fzf CLI's integration.
fish uses the built-in Catppuccin Frappé theme and hybrid key bindings, with Atuin
and zoxide enabled. This configuration requires fish 4.4 or later.
Both shells use mise at `~/.local/bin/mise` and the terminal's ANSI palette.
Open a new shell after changing prompt integrations.

`update_all` updates Homebrew, Rust, tldr, GitHub CLI extensions, mise, and fish
completions. Run `update_all --help` for section selection and cleanup options.

Use `update_all --dry-run` to print the update commands without running them.
Repeat `--except SECTION` to omit sections or use `--only SECTION` to select
them. `--check` checks command availability. `--outdated` queries Homebrew,
rustup, gh extensions and mise without installing updates. It may contact
remote services. Use `--versions` with a real update to print inventories
before and after each supported section.

## Keeping tools in sync

Install mise and run `mise install` with this configuration before running
`brew bundle`. Make sure the mise Go binary is on PATH for the Go packages.
Use mise for Go, hadolint and golangci-lint. Use Homebrew for system tools,
applications and the remaining Go commands. Pin versions in projects that
need reproducible builds. The global configuration tracks current releases.

Run `bb --preview` in fish to compare installed packages with
`~/dev/dotfiles/Brewfile`. Run `bb` to review the counts and diff before
confirming a replacement. Both commands exclude the three mise tools and
refuse an empty section that previously held packages. Existing installations
stay in place.

## Checks

Run from the repository root:

```sh
fish --no-config tests/fish/config_test.fish
fish --no-config tests/fish/update_all_test.fish
(cd .config/prompt && go test ./...)
sh .config/nvim/tests/run.sh
```
