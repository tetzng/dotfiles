function jreview --description 'Inspect the last jj snapshot without writing the working copy'
    set -l mode changes
    set -q argv[1]; and set mode $argv[1]
    if test (count $argv) -gt 1; or not contains -- "$mode" changes operations bookmarks
        echo 'Usage: jreview [changes|operations|bookmarks]' >&2
        return 2
    end
    set -l flags --ignore-working-copy --no-integrate-operation
    if test "$mode" = bookmarks
        jj $flags bookmark list --all-remotes
        return $status
    end
    set -l list log --limit 100 -r 'ancestors(@, 100)' --no-graph -T 'commit_id ++ " " ++ change_id.short(8) ++ " " ++ if(empty, "(empty) ") ++ bookmarks ++ " " ++ description.first_line() ++ "\n"'
    set -l show show
    if test "$mode" = operations
        set list op log --limit 100 --no-graph -T 'id ++ " " ++ id.short(12) ++ " " ++ description.first_line() ++ "\n"'
        set show op show
    end
    set -l id rest
    jj $flags --color never $list |
        fzf --no-multi --with-nth=2.. --prompt="jj $mode> " |
        read id rest; or return 1
    string match -qr '^([0-9a-f]{40}|[0-9a-f]{128})$' -- "$id"; or return 1
    jj $flags $show "$id"
end
