function wt --description 'Choose a jj workspace or Git worktree'
    set -l paths
    if type -q jj
        for dir in (jj --ignore-working-copy workspace list -T 'if(root,root ++ "\0")' 2>/dev/null | string split0)
            test -d "$dir"; and set -a paths "$dir"
        end
    end
    for field in (git worktree list --porcelain -z 2>/dev/null | string split0)
        string match -q 'worktree *' -- "$field"; or continue
        set -l dir (string replace 'worktree ' '' -- "$field")
        contains -- "$dir" $paths; or not test -d "$dir"; or set -a paths "$dir"
    end
    test (count $paths) -gt 0; or return 1
    printf '%s\0' $paths | __dot_pick_dir Workspace
end
