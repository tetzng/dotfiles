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

Both shells prefer mise's shims before user binaries and respect
`MISE_DATA_DIR` or `XDG_DATA_HOME`. Run
`fish --no-config tests/fish/environment_test.fish` to check the shared
editor defaults and path order in a temporary home.

In fish, use `atuin search -i --filter-mode workspace` to limit history
to a project and `atuin search -i --filter-mode session` for the current
session. The default search stays global. Atuin skips common inline
credential arguments and commands run inside `.ssh`, `.gnupg`, `.aws`
and `.password-store`. These filters apply to new Atuin entries only.
Keep secrets out of command arguments. The shells have their own histories.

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

## Setting up a Mac

1. Install the Xcode Command Line Tools, Homebrew and mise. Keep the mise
   executable at `~/.local/bin/mise`. The shell configuration assumes Apple
   Silicon Homebrew under `/opt/homebrew`.
2. Clone this repository into `~/dev/dotfiles` and enter the checkout. Inspect existing dotfiles
   before linking them. Back up existing configuration, including local
   profiles, IME dictionaries and signing material outside the repository.
3. If the destinations are unused, link the shared configuration with
   `ln -s "$PWD/.config" "$HOME/.config"` and
   `ln -s "$PWD/.zshenv" "$HOME/.zshenv"`. The configuration directory also
   receives application state. Check the ignore rules before adding paths.
4. Run `mise install`, then `mise exec -- brew bundle --file=Brewfile`.
   Review the Brewfile first. It includes GUI applications. Once jj is
   installed, run `jj git init --colocate` for a Git-only clone. Restore local
   secrets and signing keys separately. Confirm the active Git and jj
   identities before making a commit.
5. Run `mise exec -- sh .config/prompt/build.sh`, open a new shell and run
   `./dotfiles doctor`. Check the terminal font, [pane keys](.config/tmux/README.md),
   [fish navigation](.config/fish/README.md), and Japanese input. Restore
   the active input method's dictionaries separately from the tracked layouts.

## Local validation

Use Python 3.11 or newer. Run `./dotfiles check` to parse tracked shell,
JavaScript, TOML and YAML files and verify Brewfile ownership and signing
defaults. This needs Git, fish, zsh, Ruby and Node.js. Run `./dotfiles doctor`
to check the current machine. It checks the signing key's availability
without exporting it. A warning about duplicate providers can persist
after removing a declaration from the Brewfile.

Run `./dotfiles preflight --target @-` from the jj workspace containing
your changes. The base defaults to the local `main@origin`. Specify another
bookmark with `--base` when needed. This checks commits against the configured
personal GPG fingerprint and noreply address. An upstream web merge can have
a distinct valid GitHub signature. Refresh stale references explicitly with
`jj git fetch`. The command never pushes. It uses Gitleaks when available
and reports a skipped local scan otherwise.

Write documentation, commit messages and PR descriptions in English. Create
signed changes in a separate jj workspace. Publish only the intended bookmark,
review the draft and checks, and use squash merge by default. Verify the
resulting commit and the main branch checks after merging.
