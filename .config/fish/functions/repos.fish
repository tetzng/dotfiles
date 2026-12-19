function repos --description 'Inspect local repositories and switch directories'
    argparse l/list f/fetch -- $argv; or return 2
    test (count $argv) -eq 0; or return 2
    set -l dirs (__dot_repositories | string split0)
    test (count $dirs) -gt 0; or return 1
    set -l format '%-36s %-22s %8s %6s %6s'
    set -l header (printf "$format" Repository Branch Changes Ahead Behind)
    set -l rows
    for dir in $dirs
        set -l label (string replace -- "$HOME/" '~/' "$dir")
        set -l branch -
        set -l changes '?'
        set -l ahead -
        set -l behind -
        if test -e "$dir/.git"
            if set -q _flag_fetch
                git -C "$dir" fetch --quiet --no-recurse-submodules; or return 1
            end
            set -l lines (git --no-optional-locks -C "$dir" status --porcelain=v2 --branch -z | string split0)
            if test (count $lines) -gt 0
                set changes 0
                set -l skip 0
                for line in $lines
                    if test $skip -eq 1
                        set skip 0
                        continue
                    end
                    switch "$line"
                        case '# branch.head *'
                            set branch (string replace '# branch.head ' '' -- "$line")
                        case '# branch.ab *'
                            set -l counts (string split ' ' -- "$line")
                            set ahead (string sub -s 2 -- "$counts[3]")
                            set behind (string sub -s 2 -- "$counts[4]")
                        case '# *'
                        case '*'
                            string match -q '2 *' -- "$line"; and set skip 1
                            set changes (math $changes + 1)
                    end
                end
            end
        end
        if test -d "$dir/.jj"; and type -q jj
            set -l change (jj --ignore-working-copy -R "$dir" log --no-graph -r @ -T 'change_id.short(8)' 2>/dev/null)
            test -n "$change"; and set branch "jj/$change"
        end
        set -a rows (printf "$format" "$label" "$branch" "$changes" "$ahead" "$behind")
    end
    if set -q _flag_list
        printf '%s\n' "$header" $rows
        return
    end
    set -l index (for i in (seq (count $rows))
        printf '%s\t%s\n' "$i" "$rows[$i]"
    end | fzf --header="$header" --no-multi --delimiter=\t --with-nth=2.. | cut -f1)
    string match -qr '^[0-9]+$' -- "$index"; or return 1
    builtin cd -- "$dirs[$index]"
end
