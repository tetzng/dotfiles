function __dot_repositories
    set -l base "$HOME/dev"
    set -q DOTFILES_DEV_ROOT[1]; and set base "$DOTFILES_DEV_ROOT"
    test -d "$base"; or return 1
    set -l seen
    for meta in (fd --absolute-path --hidden --no-ignore --prune --max-depth 4 \
            --exclude node_modules --exclude vendor --exclude .worktrees --exclude target \
            --print0 '^\.(git|jj)$' "$base" | string split0)
        set -l dir (path dirname -- "$meta")
        contains -- "$dir" $seen; and continue
        set -a seen "$dir"
        printf '%s\0' "$dir"
    end
end
