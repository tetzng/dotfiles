function greview --description 'Inspect changed files, local history and stashes'
    set -l mode files
    if test (count $argv) -gt 1
        echo 'Usage: greview [files|log|stash]' >&2
        return 2
    end
    set -q argv[1]; and set mode $argv[1]
    set -lx GIT_OPTIONAL_LOCKS 0
    set -l repo (git -c core.fsmonitor=false rev-parse --show-toplevel); or return 1
    set -l options -C "$repo" -c core.fsmonitor=false --literal-pathspecs
    switch $mode
        case files
            set -l row
            git $options status --porcelain=v1 --no-renames --untracked-files=all -z |
                fzf --no-multi --read0 --print0 --prompt='File> ' | read -z row; or return 1
            set -l file change
            string match -qr '(?s)^(?<change>..) (?<file>.+)$' -- "$row"; or return 1
            if test "$change" = '??'
                test -f "$repo/$file"; or test -L "$repo/$file"; or return 1
                git $options diff --no-ext-diff --no-textconv --no-index -- /dev/null "./$file"
                set -l result $status
                test $result -eq 1; and return 0
                return $result
            end
            git $options diff --no-ext-diff --no-textconv --cached -- "$file"; or return 1
            git $options diff --no-ext-diff --no-textconv -- "$file"
        case log stash
            set -l revisions log
            test "$mode" = stash; and set revisions stash list
            set -l oid subject
            git $options --no-pager $revisions --no-color --format='%H %h %s' |
                fzf --no-multi --with-nth=2.. --prompt="$mode> " --preview 'git --no-pager -c core.fsmonitor=false show --no-ext-diff --no-textconv --first-parent --color=always --stat --patch {1} --' |
                read oid subject; or return 1
            string match -qr '^[0-9a-f]{40}([0-9a-f]{24})?$' -- "$oid"; or return 1
            git $options show --no-ext-diff --no-textconv --first-parent --patch "$oid" --
        case '*'
            echo 'Usage: greview [files|log|stash]' >&2
            return 2
    end
end
