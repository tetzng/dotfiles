#!/usr/bin/env fish
set -l repo (path resolve (path dirname (status filename))/../..)
set -p fish_function_path "$repo/.config/fish/functions"
set -gx DOTFILES_DEV_ROOT (mktemp -d | path resolve); or exit 1
set -l first "$DOTFILES_DEV_ROOT/project one"
set -l second "$DOTFILES_DEV_ROOT/team/second"
set -l linked "$DOTFILES_DEV_ROOT/linked checkout"
set -gx GIT_CONFIG_GLOBAL /dev/null
set -gx GIT_CONFIG_NOSYSTEM 1
set -gx FZF_DEFAULT_OPTS_FILE /dev/null
git init -q -b main "$first"; or exit 1
git init -q -b main "$second"; or exit 1
git -C "$first" -c user.name=Test -c user.email=test@example.org commit -qm fixture --allow-empty; or exit 1
git -C "$first" worktree add -q --detach "$linked"; or exit 1
echo change >"$second/local file"
mkdir "$first/src"
set -gx FZF_DEFAULT_OPTS '--filter=project'
p; and test "$PWD" = "$first"; or exit 1
cd src
root; and test "$PWD" = "$first"; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=linked'
wt; and test "$PWD" = "$linked"; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=second'
repos --list | string match -qr 'team/second\s+main\s+1\s+-\s+-'; or exit 1
repos; and test "$PWD" = "$second"; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=team'
up; and test "$PWD" = "$DOTFILES_DEV_ROOT/team"; or exit 1
set -gx FZF_DEFAULT_OPTS '--filter=no-such-project'
p; and exit 1
test "$PWD" = "$DOTFILES_DEV_ROOT/team"; or exit 1
function yazi
    set -l file (string replace -- '--cwd-file=' '' "$argv[-1]")
    printf '%s' "$DOTFILES_DEV_ROOT/project one" >"$file"
    test "$argv[1]" = newline; and echo >>"$file"
    test "$argv[1]" != fail
end
y fail; and exit 1
test "$PWD" = "$DOTFILES_DEV_ROOT/team"; or exit 1
y; and test "$PWD" = "$first"; or exit 1
cd "$second"
y newline; and test "$PWD" = "$first"; or exit 1
paths | string match -q '*system*'; or exit 1
whichall fish | string match -q '*fish*'; or exit 1
cd "$repo"; or exit 1
command rm -rf -- "$DOTFILES_DEV_ROOT"
echo 'Local project, worktree, status, parent, cancellation and Yazi tests passed'
