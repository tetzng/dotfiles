test -n "$XDG_CONFIG_HOME"; or set -gx XDG_CONFIG_HOME "$HOME/.config"
test -n "$XDG_DATA_HOME"; or set -gx XDG_DATA_HOME "$HOME/.local/share"
test -n "$XDG_CACHE_HOME"; or set -gx XDG_CACHE_HOME "$HOME/.cache"

set -gx EDITOR nvim
set -gx VISUAL nvim

if not status is-interactive
    return 0
end

if isatty stdin
    set -gx GPG_TTY (tty)
end

# remove greeting message
set -g fish_greeting

set -g fish_key_bindings fish_hybrid_key_bindings

if test -f "$XDG_CONFIG_HOME/fish/secrets.fish"
    source "$XDG_CONFIG_HOME/fish/secrets.fish"
end

# Homebrew
if test -x /opt/homebrew/bin/brew
    if test "$HOMEBREW_PREFIX" = /opt/homebrew
        and test "$HOMEBREW_CELLAR" = /opt/homebrew/Cellar
        and test "$HOMEBREW_REPOSITORY" = /opt/homebrew
        and contains -- /opt/homebrew/share/info $INFOPATH
        fish_add_path --global --move --path /opt/homebrew/bin /opt/homebrew/sbin
        if test -n "$MANPATH"
            set -gx MANPATH :(string trim --chars : -- "$MANPATH")
        end
    else
        eval (/opt/homebrew/bin/brew shellenv fish)
    end
end

# User and keg-only tools override Homebrew and system binaries.
set -l mise_data "$XDG_DATA_HOME/mise"
test -n "$MISE_DATA_DIR"; and set mise_data "$MISE_DATA_DIR"
fish_add_path --global --move --path \
    "$mise_data/shims" \
    $HOME/.local/bin \
    $HOME/dev/bin \
    $HOME/.cargo/bin \
    $HOME/go/bin \
    $HOME/.pub-cache/bin \
    /opt/homebrew/opt/curl/bin \
    /opt/homebrew/opt/libpq/bin

# Optional tool-specific paths are fallbacks and should not shadow system tools.
fish_add_path --global --move --append --path \
    /nix/var/nix/profiles/default/bin \
    $HOME/.lmstudio/bin \
    /Applications/Obsidian.app/Contents/MacOS

# The native prompt displays virtualenv names itself, without a second prefix.
set -gx VIRTUAL_ENV_DISABLE_PROMPT 1

# atuin
if type -q atuin
    atuin init fish | source
end

# zoxide
if type -q zoxide
    zoxide init fish | source
    set -x _ZO_DATA_DIR $XDG_DATA_HOME/zoxide
end

# jj
if type -q jj
    set -x JJ_CONFIG $XDG_CONFIG_HOME/jj/config.toml
end

# abbr
abbr -a .. "cd .."
abbr -a ... "cd ../.."
abbr -a .... "cd ../../.."
abbr -a b brew
abbr -a bd "brew doctor"
abbr -a ca cargo
abbr -a cl claude
abbr -a co colima
abbr -a cx codex
abbr -a d docker
abbr -a da "docker attach"
abbr -a dc "docker compose"
abbr -a dcd "docker compose down"
abbr -a dcr "docker compose run --rm"
abbr -a dcu "docker compose up"
abbr -a de "docker exec -it"
abbr -a e exit
abbr -a g git
abbr -a ga "git add"
abbr -a ga. "git add ."
abbr -a gaa "git add ."
abbr -a gb "git branch"
abbr -a gc "git commit"
abbr -a gca "git commit --amend"
abbr -a gcho "git checkout"
abbr -a gd "git diff"
abbr -a gf "git fetch"
abbr -a gfp "git fetch -p"
abbr -a gi "git init"
abbr -a gl "git log"
abbr -a gll "git pull"
abbr -a gr "git remote"
abbr -a grs "git reset"
abbr -a gs "git status"
abbr -a gsh "git push"
abbr -a gsho "git push origin HEAD"
abbr -a gsw "git switch"
abbr -a jb "jj bookmark"
abbr -a jc --set-cursor 'jj commit -m "%"'
abbr -a jd "jj diff"
abbr -a jde "jj describe"
abbr -a je "jj edit"
abbr -a jf "jj git fetch"
abbr -a ji "jj git init"
abbr -a jl "jj log"
abbr -a jn "jj new"
abbr -a jr "jj git remote"
abbr -a js "jj status"
abbr -a jsh "jj git push"
abbr -a jshn --set-cursor 'jj git push --named %=@-'
abbr -a jsp "jj split"
abbr -a jt "jj tug"
abbr -a ju "jj undo"
abbr -a jui jjui
abbr -a k "eza --tree"
abbr -a l "eza --color auto --icons auto --group-directories-first"
abbr -a la "eza --color auto --icons auto --group-directories-first --all --git"
abbr -a ldd lazydocker
abbr -a lgg lazygit
abbr -a ll "eza --color auto --icons auto --group-directories-first --all --git --long"
abbr -a m mise
abbr -a nb "git switch -c"
abbr -a oc opencode
abbr -a pr "gh pr view --web"
abbr -a repo "gh repo view --web"
abbr -a si "silicon --output $HOME/Downloads/silicon_(date +%Y-%m-%d_%H%M%S).png"
abbr -a sic "silicon --output $HOME/Downloads/silicon_(date +%Y-%m-%d_%H%M%S).png --from-clipboard -l"
abbr -a t task
abbr -a tf terraform
abbr -a tl tldr
abbr -a v nvim
abbr -a xf "exec fish -l"
abbr -a za "zellij attach -c dev"
abbr -a ze zellij

# Use fish's built-in Catppuccin Frappé theme.
fish_config theme choose catppuccin-frappe

# mise-managed runtimes have the highest priority.
if test -x $HOME/.local/bin/mise
    $HOME/.local/bin/mise activate fish | source
end
