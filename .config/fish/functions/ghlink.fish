function ghlink --description 'Copy a GitHub permalink to a file at HEAD'
    argparse p/print -- $argv; or return 2
    if test (count $argv) -lt 1; or test (count $argv) -gt 3
        echo 'Usage: ghlink [--print] FILE [FIRST [LAST]]' >&2
        return 2
    end
    for line in $argv[2..]
        string match -qr '^[1-9][0-9]{0,8}$' -- "$line"; or return 2
    end
    test -n "$argv[1]"; and not test -d "$argv[1]"; or return 2
    set -l anchor
    if set -q argv[2]
        set anchor "#L$argv[2]"
        if set -q argv[3]
            test "$argv[3]" -ge "$argv[2]"; or return 2
            set anchor "$anchor-L$argv[3]"
        end
    end

    set -lx GIT_NO_LAZY_FETCH 1
    set -lx GIT_NO_REPLACE_OBJECTS 1
    set -l remote (git remote get-url origin | string collect); or return 1
    set -l slug
    if not string match -qr '^(?:git@github\.com:|ssh://git@github\.com/|https://github\.com/)(?<slug>[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+?)(?:\.git)?/?$' -- "$remote"
        echo 'A GitHub origin is required.' >&2
        return 1
    end
    set -l head (git rev-parse --verify HEAD); or return 1
    set -l rows (git --literal-pathspecs ls-tree -z --full-name "$head" -- "$argv[1]" | string split0)
    test (count $rows) -eq 1; or return 1
    set -l file
    set -l blob
    string match -qr '(?s)^100[0-7]{3} blob (?<blob>[0-9a-f]+)\t(?<file>.+)$' -- "$rows[1]"; or return 1
    if set -q argv[2]
        git cat-file blob "$blob" | env LC_ALL=C awk -v n="$argv[-1]" 'END { exit NR < n }'; or return 1
        test "$pipestatus[1]" -eq 0; or return 1
    end
    set -l encoded (string escape --style=url -- "$file")
    set -l url "https://github.com/$slug/blob/$head/$encoded$anchor"
    if set -q _flag_print
        printf '%s\n' "$url"
    else
        printf %s "$url" | pbcopy
    end
end
