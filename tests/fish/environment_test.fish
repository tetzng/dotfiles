#!/usr/bin/env fish
set -l repo (path resolve (path dirname (status filename))/../..)
set -l sandbox (mktemp -d | path resolve); or exit 1
set -l home "$sandbox/test home"
set -l data "$sandbox/data home"
set -l preferred "$home/.local/bin" "$home/dev/bin" \
    "$home/.cargo/bin" "$home/go/bin" "$home/.pub-cache/bin"
set -l fallback "$home/.lmstudio/bin"
mkdir -p "$data/mise/shims" "$home/.local/share/mise/shims" "$sandbox/override/shims" $preferred "$fallback" "$sandbox/config/fish" "$sandbox/config/zsh"; or exit 1
command cp "$repo/.config/fish/config.fish" "$sandbox/config/fish/"
command cp "$repo/.config/zsh/.zshenv" "$repo/.config/zsh/.zpath" "$sandbox/config/zsh/"
for scenario in xdg default override
    set -l xdg "$data"
    set -l override ""
    set -l shims "$data/mise/shims"
    switch $scenario
        case default
            set xdg ""
            set shims "$home/.local/share/mise/shims"
        case override
            set override "$sandbox/override"
            set shims "$override/shims"
    end
    set -l test_env HOME="$home" XDG_CONFIG_HOME="$sandbox/config" XDG_DATA_HOME="$xdg" MISE_DATA_DIR="$override" PATH=/usr/bin:/bin \
        XDG_CACHE_HOME="$sandbox/cache" ZDOTDIR="$sandbox/config/zsh" TERM=xterm-256color
    set -l expected nvim nvim "$shims" $preferred /usr/bin "$fallback"
    set -l fish_path (env $test_env (status fish-path) --no-config -ic '
        source "$XDG_CONFIG_HOME/fish/config.fish"
        printf "%s\n" "$EDITOR" "$VISUAL" $PATH
    ' 2>"$sandbox/fish.log")
    set -l zsh_path (env $test_env (command -s zsh) -fc '
        source "$ZDOTDIR/.zshenv"
        printf "%s\n" "$EDITOR" "$VISUAL" "${path[@]}"
    ' 2>"$sandbox/zsh.log")
    for shell in fish_path zsh_path
        set -l selected
        for item in $$shell
            contains -- "$item" $expected; and set -a selected "$item"
        end
        if test (count $selected) -ne (count $expected); or test (string join : -- $selected) != (string join : -- $expected)
            printf '%s differs from the shared search order\n' "$shell" >&2
            printf '%s\n' $selected >&2
            exit 1
        end
    end
end
if test -x /opt/homebrew/bin/brew
    env HOME="$home" XDG_CONFIG_HOME="$sandbox/config" XDG_DATA_HOME="$data" XDG_CACHE_HOME="$sandbox/cache" \
        TERM=xterm-256color HOMEBREW_PREFIX=/opt/homebrew HOMEBREW_CELLAR=/opt/homebrew/Cellar \
        HOMEBREW_REPOSITORY=/opt/homebrew INFOPATH="/opt/homebrew/share/info:/other:" MANPATH=/custom/man \
        PATH="/usr/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/bin" \
        (status fish-path) --no-config -ic '
        source "$XDG_CONFIG_HOME/fish/config.fish"
        test (string join : -- $INFOPATH) = "/opt/homebrew/share/info:/other:"; or exit 1
        test "$MANPATH" = ":/custom/man"; or exit 1
        set -l brew_index (contains -i -- /opt/homebrew/bin $PATH); or exit 1
        test $brew_index -lt (contains -i -- /usr/bin $PATH); or exit 1
        test $brew_index -gt (contains -i -- "$HOME/.local/bin" $PATH); or exit 1
    '; or begin
        echo "Nested fish did not preserve the Homebrew environment" >&2
        exit 1
    end
end
command rm -rf -- "$sandbox"
echo 'fish and zsh agree on editor defaults and preferred and fallback paths'
