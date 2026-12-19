function fish_title
    set -l prefix
    if test -n "$SSH_TTY"; or test -n "$SSH_CONNECTION"
        set prefix "[SSH] "
    end
    set -l title (prompt_pwd -d 1 -D 1 | string replace -ra '[[:cntrl:]]' '?')
    set -l program
    if set -q argv[1]
        string match -qr '^(?<program>[a-zA-Z0-9_./-]+)(?:\s|$)' -- "$argv[1]"
    end
    if test -n "$program"; and test "$program" != fish
        set title "$title · "(path basename -- "$program" | string sub -l 32)
    end
    printf '%s%s\n' "$prefix" "$title"
end
