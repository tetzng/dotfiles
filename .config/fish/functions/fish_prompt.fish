# A new command line refreshes project data; a vi-mode redraw reuses it.
function __dotfiles_prompt_refresh --on-event fish_prompt
    set -g __dotfiles_prompt_dirty 1
end

function fish_prompt --description 'Project, environment, and command context'
    set -l last_status $status

    if not set -q __dotfiles_prompt_body; or set -q __dotfiles_prompt_dirty; or test "$__dotfiles_prompt_pwd" != "$PWD"
        set -g __dotfiles_prompt_status $last_status
        set -l duration 0
        if set -q CMD_DURATION
            set duration $CMD_DURATION
        end
        set -l job_count (count (jobs --pid 2>/dev/null))
        set -l helper "$XDG_CONFIG_HOME/prompt/bin/dotfiles-prompt"
        set -l rendered
        if test -x "$helper"
            set -lx DOTFILES_PROMPT_WIDTH "$COLUMNS"
            set -lx DOTFILES_PROMPT_STATUS "$last_status"
            set rendered (command "$helper" \
                --shell fish --path "$PWD" --duration "$duration" --jobs "$job_count" \
                2>/dev/null | string collect)
        end
        if test -n "$rendered"
            set -g __dotfiles_prompt_body "$rendered"
        else
            set -g __dotfiles_prompt_body (set_color --bold cyan)(prompt_pwd --dir-length=0)(set_color normal)\n
        end
        set -g __dotfiles_prompt_pwd "$PWD"
        set -e __dotfiles_prompt_dirty
    end

    printf '%s' "$__dotfiles_prompt_body"
    set -l symbol '❯'
    set -l color 32
    if test $__dotfiles_prompt_status -ne 0
        set color 31
    end
    switch $fish_bind_mode
        case default operator
            set symbol '❮'
            set color 32
        case visual
            set symbol '❮'
            set color 33
        case replace replace_one
            set symbol '❮'
            set color 35
    end
    printf '\e[1;%sm%s\e[0m ' $color "$symbol"
end
