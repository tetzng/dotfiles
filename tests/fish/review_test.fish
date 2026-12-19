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
printf 'initial\nsecond\nthird' >'file [1]'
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
git remote add origin git@github.com:example/repository.git
set -l head (git rev-parse HEAD)
set -l url "https://github.com/example/repository/blob/$head/file%20%5B1%5D"
test (ghlink --print '../file [1]') = "$url"; or exit 1
test (ghlink --print '../file [1]' 1 3) = "$url#L1-L3"; or exit 1
test (ghlink --print '../file [1]' 2) = "$url#L2"; or exit 1
function pbcopy
    command cat >"$PWD/clipboard"
end
ghlink '../file [1]' 2; or exit 1
test (cat clipboard) = "$url#L2"; or exit 1
ghlink '../file [1]' 4 2>/dev/null; and exit 1
ghlink '../file [1]' 9 5 2>/dev/null; and exit 1
ghlink '../file [1]' 0 2>/dev/null; and exit 1
ghlink "../$unusual" 2>/dev/null; and exit 1
test (cat clipboard) = "$url#L2"; or exit 1
git remote set-url origin https://github.com/example/repository
set -l odd '日本 #%.txt'
printf 'one\n' >"$odd"
git add -- "$odd"
git commit -qm 'add a path with punctuation'; or exit 1
set head (git rev-parse HEAD)
test (ghlink --print "$odd") = "https://github.com/example/repository/blob/$head/sub/%E6%97%A5%E6%9C%AC%20%23%25.txt"; or exit 1
git replace "$head" (git rev-parse HEAD^); or exit 1
test (ghlink --print "$odd") = "https://github.com/example/repository/blob/$head/sub/%E6%97%A5%E6%9C%AC%20%23%25.txt"; or exit 1
git remote set-url origin https://example.invalid/example/repository
ghlink "$odd" 2>/dev/null; and exit 1
test (cat clipboard) = "$url#L2"; or exit 1
cd "$root"; or exit 1
command rm -rf -- "$sandbox"
echo 'File diffs, history, stash, GitHub selection, permalinks and cancellation passed'
