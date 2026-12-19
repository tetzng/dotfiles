function psession --description 'Open a project session or pick an existing session'
    argparse p/pick -- $argv; or return 2
    set -l mux tmux
    set -q argv[1]; and set mux $argv[1]
    if test (count $argv) -gt 1; or not contains -- "$mux" tmux zellij
        echo 'Usage: psession [--pick] [tmux|zellij]' >&2
        return 2
    end
    if test -n "$ZELLIJ"; or begin; test -n "$TMUX"; and test "$mux" = zellij; end
        echo 'Open this session from outside the current multiplexer.' >&2
        return 1
    end

    set -l name
    set -l directory
    if set -q _flag_pick
        if test "$mux" = tmux
            tmux list-sessions -F '#{session_name}' | fzf --no-multi --prompt='tmux> ' | read name; or return 1
        else
            zellij list-sessions --short --no-formatting | fzf --no-multi --prompt='Zellij> ' | read name; or return 1
        end
        test -n "$name"; and not string match -q -- '-*' "$name"; or return 1
    else
        set directory (git -c core.fsmonitor=false rev-parse --show-toplevel 2>/dev/null | string collect)
        test -n "$directory"; or set directory (pwd -P | string collect)
        test -d "$directory"; or return 1
        set -l label (path basename -- "$directory" | string replace -ra '[^a-zA-Z0-9_-]' _ | string sub -l 28)
        set -l suffix (printf %s "$directory" | cksum | cut -d ' ' -f1)
        set name "p-$label-$suffix"
    end

    if test "$mux" = zellij
        if set -q _flag_pick
            zellij attach "$name"
        else
            env -C "$directory" zellij attach --create "$name"
        end
    else if test -n "$TMUX"
        if not set -q _flag_pick; and not tmux has-session -t "=$name" 2>/dev/null
            env -C "$directory" tmux new-session -d -s "$name"; or return 1
        end
        tmux switch-client -t "=$name"
    else if set -q _flag_pick
        tmux attach-session -t "=$name"
    else
        env -C "$directory" tmux new-session -A -s "$name"
    end
end
