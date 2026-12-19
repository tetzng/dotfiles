function __dot_pick_dir
    set -l target
    fzf --read0 --print0 --no-multi --prompt="$argv[1]> " --preview 'ls -A -- {} | head -40' | read -z target; or return 1
    test (count $target) -eq 1; and test -d "$target"; or return 1
    builtin cd -- "$target"
end
