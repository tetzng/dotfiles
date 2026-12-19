#!/usr/bin/env fish
set -l root (path resolve (path dirname (status filename))/../..)
set -p fish_function_path "$root/.config/fish/functions"
source "$root/.config/fish/functions/fish_title.fish"
set -l sandbox (mktemp -d | path resolve); or exit 1
set -gx FZF_DEFAULT_OPTS_FILE /dev/null
set -gx FZF_DEFAULT_OPTS '--filter=existing'
set -gx GIT_CONFIG_GLOBAL /dev/null
set -gx GIT_CONFIG_NOSYSTEM 1
set -gx TMUX ""
set -gx ZELLIJ ""
set -gx SSH_CONNECTION ""
set -gx SSH_TTY ""
set -l one "$sandbox/one/project name#S;"
set -l two "$sandbox/two/project name#S;"
git init -q "$one"; or exit 1
git init -q "$two"; or exit 1
mkdir "$one/src" "$sandbox/bin"
printf '%s\n' '#!/bin/sh' 'pwd -P' 'printf "%s\n" "$@"' >"$sandbox/bin/zellij"
printf '%s\n' '#!/bin/sh' 'echo "$4"' 'pwd -P' >"$sandbox/bin/tmux"
chmod 755 "$sandbox/bin/zellij" "$sandbox/bin/tmux"
set -px PATH "$sandbox/bin"
function tmux
    switch "$argv[1]"
        case list-sessions
            printf '%s\n' other 'existing project'
        case has-session
            return 0
        case '*'
            string join ' ' -- $argv
    end
end

cd "$one/src"; or exit 1
set -l session (psession)
test "$session[2]" = "$one"; or exit 1
test (psession --pick) = 'attach-session -t =existing project'; or exit 1
test (TMUX=fixture psession) = "switch-client -t =$session[1]"; or exit 1
set -l result (psession zellij)
test "$result[1]" = "$one"; and test "$result[4]" = "$session[1]"; or exit 1
test (pwd -P) = "$one/src"; or exit 1
ZELLIJ=fixture psession zellij 2>/dev/null; and exit 1
set -gx FZF_DEFAULT_OPTS '--filter=missing'
psession --pick; and exit 1
cd "$two"; or exit 1
set -l second (psession)
test "$session[1]" != "$second[1]"; or exit 1
SSH_TTY=/dev/test fish_title 'git status' | string match -qr '^\[SSH\] .*project name#S; · git$'; or exit 1
fish_title 'NAME=private app --arg' | string match -q '*private*'; and exit 1
cd "$root"; or exit 1
command rm -rf -- "$sandbox"
echo 'Project session, cancellation, path and terminal title checks passed'
