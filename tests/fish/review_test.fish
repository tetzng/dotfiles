#!/usr/bin/env fish
set -l root (path resolve (path dirname (status filename))/../..)
set -p fish_function_path "$root/.config/fish/functions"
set -l sandbox (mktemp -d | path resolve); or exit 1
set -gx GIT_CONFIG_GLOBAL /dev/null
set -gx GIT_CONFIG_NOSYSTEM 1
set -gx FZF_DEFAULT_OPTS_FILE /dev/null
git init -q -b main "$sandbox/repo space"; or exit 1
cd "$sandbox/repo space"; or exit 1
git config user.name Fixture
git config user.email fixture@example.invalid
echo initial >'file [1]'
echo original >'file 1'
git add .
git commit -qm 'initial commit'; or exit 1
echo saved >'file 1'
git add 'file 1'
git stash push -qm 'saved entry'; or exit 1
echo staged >'file [1]'
git --literal-pathspecs add -- 'file [1]'
echo unstaged >'file [1]'
echo other >'file 1'
set -l unusual (string unescape -- '-日本語\\nsecond' | string collect)
echo new >"$unusual"
echo dash >./-
mkdir sub
set -l before (git status --porcelain=v1 | string collect)
cd sub
set -gx FZF_DEFAULT_OPTS '--filter=[1]'
set -l changes (greview | string collect)
for expected in +staged +unstaged
    string match -q "*$expected*" -- "$changes"; or exit 1
end
string match -q '*+other*' -- "$changes"; and exit 1
set -gx FZF_DEFAULT_OPTS '--filter=日本語'
greview files | string match -q -- '+new'; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=-'
greview files </dev/null | string match -q -- '+dash'; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=initial'
greview log | string match -q -- '+initial'; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=saved'
greview stash | string match -q -- '+saved'; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=absent'
greview; and exit 1
test (git status --porcelain=v1 | string collect) = "$before"; or exit 1

function gh
    if test "$argv[2]" = list
        printf '72\tTest title with a $variable\n'
    else
        string join ' ' -- $argv
    end
end
set -gx FZF_DEFAULT_OPTS '--filter=Test'
for mode in issue pr run
    test (ghpick $mode) = "$mode view 72 --web"; or exit 1
end
set -gx FZF_DEFAULT_OPTS '--filter=missing'
ghpick issue; and exit 1
cd "$root"; or exit 1
command rm -rf -- "$sandbox"
echo 'File diffs, history, stash, GitHub selection and cancellation passed'
