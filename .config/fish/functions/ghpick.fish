function ghpick --description 'Open a GitHub pull request, issue or workflow run'
    set -l kind pr
    set -q argv[1]; and set kind $argv[1]
    if test (count $argv) -gt 1; or not contains -- "$kind" pr issue run
        echo 'Usage: ghpick [pr|issue|run]' >&2
        return 2
    end
    set -l fields number,title
    set -l query '.[] | [.number,.title] | @tsv'
    if test "$kind" = run
        set fields databaseId,workflowName,status,conclusion,headBranch,displayTitle
        set query '.[] | [.databaseId,.workflowName,(if .conclusion == "" then .status else .conclusion end),.headBranch,.displayTitle] | @tsv'
    end
    set -l id
    gh "$kind" list --limit 100 --json $fields --jq $query |
        fzf --no-multi --prompt="GitHub $kind> " |
        cut -f1 | read id; or return 1
    string match -qr '^[0-9]+$' -- "$id"; or return 1
    gh "$kind" view "$id" --web
end
