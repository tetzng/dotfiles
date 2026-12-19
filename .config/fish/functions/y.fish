function y --description 'Change directory on exit from Yazi'
    set -l file (mktemp); or return 1
    yazi $argv --cwd-file="$file"
    set -l result $status
    set -l dir (string collect --no-trim-newlines <"$file")
    if not test -d "$dir"
        set dir (string collect <"$file")
    end
    command rm -f -- "$file"
    test $result -eq 0; or return $result
    if test -n "$dir"; and test "$dir" != "$PWD"
        builtin cd -- "$dir"
    end
end
