#!/usr/bin/env fish

set -l repo_root (path resolve (path dirname (status filename))/../..)
set -l config_file "$repo_root/.config/fish/config.fish"
set -l test_home (mktemp -d)

if test -z "$test_home"
    printf 'not ok - creates an isolated home directory\n' >&2
    exit 1
end

# Avoid fish's first-start background generation while this temporary home is removed.
mkdir -p "$test_home/.config/fish" \
    "$test_home/.cache/fish/generated_completions"

# Without the old migration snippet, config.fish must still enable hybrid keys.
# Setting fish_default_key_bindings instead of fish_key_bindings loses insert mode.
set -l source_command \
    "source "(string escape -- "$config_file")"; __fish_config_interactive; bind --preset --mode insert ctrl-a; fish_config theme dump > "(string escape -- "$test_home/actual.theme")
set -l output (env \
    HOME="$test_home" \
    XDG_CONFIG_HOME="$test_home/.config" \
    XDG_DATA_HOME="$test_home/.local/share" \
    XDG_CACHE_HOME="$test_home/.cache" \
    fish --no-config --interactive --command "$source_command" 2>/dev/null)
set -l result $status
set -l output_text (string join \n -- $output)
set -l failures 0

# Compare with fish's built-in theme in an isolated home with no theme files.
env \
    HOME="$test_home" \
    XDG_CONFIG_HOME="$test_home/.config" \
    XDG_DATA_HOME="$test_home/.local/share" \
    XDG_CACHE_HOME="$test_home/.cache" \
    fish --no-config --command \
    'fish_config theme choose catppuccin-frappe; or exit 1; fish_config theme dump' >"$test_home/expected.theme"
set -l theme_result $status

if test $result -ne 0
    printf 'not ok - loads fish config in an isolated interactive shell\n' >&2
    set failures (math $failures + 1)
end

if string match --quiet -- '*-M insert ctrl-a beginning-of-line*' "$output_text"
    printf 'ok - hybrid insert mode retains Emacs line navigation without migration files\n'
else
    printf 'not ok - hybrid insert mode retains Emacs line navigation without migration files\n' >&2
    set failures (math $failures + 1)
end

if test $theme_result -eq 0; and command cmp -s "$test_home/expected.theme" "$test_home/actual.theme"
    printf 'ok - loads the built-in Catppuccin Frappé theme without local theme files\n'
else
    printf 'not ok - loads the built-in Catppuccin Frappé theme without local theme files\n' >&2
    set failures (math $failures + 1)
end

set -gx HOME "$test_home/with spaces"
set -l manifest "$HOME/dev/dotfiles/Brewfile"
mkdir -p (path dirname "$manifest")
printf '%s\n' 'brew "old"' 'go "example.org/cli"' >"$manifest"
command cp "$manifest" "$test_home/original"
source "$repo_root/.config/fish/functions/bb.fish"

function brew
    test "$GOBIN" = "$HOME/go/bin"; and test "$HOMEBREW_GOBIN" = "$GOBIN"; or return 1
    test (count $argv) -eq 3; or return 1
    test "$argv[1]" = bundle; or return 1
    test "$argv[2]" = dump; or return 1
    test "$argv[3]" = --file=-; or return 1
    printf '%s\n' '# Runtime' 'brew "go"' 'brew "hadolint"' '# Kept' 'brew "git"' \
        'go "github.com/golangci/golangci-lint/cmd/golangci-lint"'
    switch "$scenario"
        case broken
            return 1
        case empty
            return 0
        case concurrent
            echo 'brew "another"' >>"$HOME/dev/dotfiles/Brewfile"
    end
    echo 'go "example.org/cli"'
end

for name in preview cancel broken empty concurrent apply
    set -g scenario "$name"
    command cp "$test_home/original" "$manifest"
    set -l expected 0
    set -l args
    set -l answer yes
    switch "$scenario"
        case preview
            set args --preview
        case cancel
            set answer no
        case broken empty concurrent
            set expected 1
    end
    echo "$answer" | bb $args >"$test_home/log" 2>&1
    set -l actual $status
    command cp "$test_home/original" "$test_home/expected"
    switch "$scenario"
        case concurrent
            echo 'brew "another"' >>"$test_home/expected"
        case apply
            printf '%s\n' '# Kept' 'brew "git"' 'go "example.org/cli"' >"$test_home/expected"
    end
    if test "$actual" = "$expected"; and command cmp -s "$test_home/expected" "$manifest"
        echo "ok - Brewfile $scenario"
    else
        echo "not ok - Brewfile $scenario" >&2
        cat "$test_home/log" >&2
        set failures (math $failures + 1)
    end
end

command rm -rf -- "$test_home"

if test $failures -gt 0
    exit 1
end

printf 'all fish config tests passed\n'
