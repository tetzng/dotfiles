function up --description 'Choose a parent directory'
    set -l dir "$PWD"
    while test "$dir" != /
        set dir (path dirname -- "$dir")
        printf '%s\0' "$dir"
    end | __dot_pick_dir Parent
end
