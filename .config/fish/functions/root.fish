function root --description 'Go to the root of this repository'
    set -l dir (git rev-parse --show-toplevel 2>/dev/null)
    if not test -d "$dir"
        set dir (jj --ignore-working-copy root 2>/dev/null); or return 1
    end
    builtin cd -- "$dir"
end
