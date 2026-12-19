function bb --description 'Preview and confirm a Brewfile refresh'
    argparse p/preview -- $argv; or return 2
    if test (count $argv) -ne 0
        echo 'Usage: bb [--preview]' >&2
        return 2
    end
    set -l target "$HOME/dev/dotfiles/Brewfile"
    if not test -f "$target"; or test -L "$target"
        echo "Expected a regular file at $target" >&2
        return 1
    end

    set -l dir (mktemp -d "$target.XXXXXXXX"); or return 1
    __bb_refresh "$target" "$dir" $_flag_preview
    set -l result $status
    command rm -f -- "$dir"/{original,dump,candidate}
    command rmdir "$dir"
    return $result
end

function __bb_refresh --argument-names target dir preview
    command cp -p "$target" "$dir/original"; or return 1
    set -lx GOBIN "$HOME/go/bin"
    set -lx HOMEBREW_GOBIN "$GOBIN"
    set -lx HOMEBREW_NO_AUTO_UPDATE 1
    brew bundle dump --file=- >"$dir/dump"; or return 1
    command cp -p "$dir/original" "$dir/candidate"; or return 1
    awk '
        /^#/ { notes = notes $0 "\n"; next }
        /^brew "(go|hadolint)"(,|$)/ || /^go "github.com\/golangci\/golangci-lint\/cmd\/golangci-lint"$/ { notes = ""; next }
        { printf "%s%s\n", notes, $0; notes = "" }
    ' "$dir/dump" >"$dir/candidate"; or return 1

    for kind in tap brew cask go
        set -l old (command grep -c "^$kind \"" "$dir/original")
        set -l new (command grep -c "^$kind \"" "$dir/candidate")
        printf '%-6s %3d -> %3d\n' $kind $old $new
        if test "$old" -gt 0; and test "$new" -eq 0
            echo "Refusing to drop all $kind entries." >&2
            return 1
        end
    end
    command diff -u "$dir/original" "$dir/candidate"
    switch $status
        case 0
            echo 'Brewfile is up to date.'
            return 0
        case 1
        case '*'
            return 1
    end
    test -z "$preview"; or return 0
    read -l -P 'Replace the dotfiles Brewfile? [y/N] ' answer; or return 1
    string match -qri '^y(es)?$' -- "$answer"; or return 0
    if test -L "$target"; or not command cmp -s "$dir/original" "$target"
        echo 'Brewfile changed during preview. Run bb again.' >&2
        return 1
    end
    command mv "$dir/candidate" "$target"
end
