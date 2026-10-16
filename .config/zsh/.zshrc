if [[ -t 0 ]]; then
  export GPG_TTY=$(tty)
fi

# Keep the existing macOS history file, after /etc/zshrc has been loaded.
HISTFILE="$ZDOTDIR/.zsh_history"
HISTSIZE=2000
SAVEHIST=1000

# mise
if [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate zsh)"
fi

# Native prompt and vi mode; load before fzf adds its key bindings.
source "$ZDOTDIR/.prompt.zsh"

# Standard completion, including completion files installed by Homebrew.
typeset -U fpath
if [[ -d /opt/homebrew/share/zsh/site-functions ]]; then
  fpath=(/opt/homebrew/share/zsh/site-functions $fpath)
fi
zmodload zsh/complist
autoload -Uz compinit
compinit

# Use ordinary Tab completion before entering menu selection.
setopt auto_list auto_menu always_last_prompt
unsetopt menu_complete list_beep
zstyle ':completion:*' menu select=2
zstyle ':completion:*' verbose no
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%F{cyan}%d%f'
zstyle ':completion:*:messages' format '%F{yellow}%d%f'
zstyle ':completion:*:warnings' format '%F{red}No matches for: %d%f'

# Prefer ordinary matches; broaden only when the previous pass found nothing.
zstyle ':completion:*' matcher-list \
  '' \
  'm:{a-zA-Z}={A-Za-z}' \
  'm:{a-zA-Z}={A-Za-z} r:|[._-]=* l:|=* r:|=*'

# ANSI colors follow the terminal's Catppuccin palette in both light and dark mode.
zstyle ':completion:*' list-colors 'di=34' 'ln=36' 'ex=32' 'or=31' 'ma=7'
zstyle ':completion:*' select-prompt '%F{cyan}%p — Tab / Shift-Tab: move, Enter: select, Ctrl-G: cancel%f'

# These bindings apply only while selecting completion candidates.
bindkey -M menuselect '^I' menu-complete
bindkey -M menuselect '^[[Z' reverse-menu-complete
bindkey -M menuselect h backward-char
bindkey -M menuselect j down-line-or-history
bindkey -M menuselect k up-line-or-history
bindkey -M menuselect l forward-char
bindkey -M menuselect '^M' accept-line
bindkey -M menuselect '^G' send-break

# Load the installed CLI's integration directly, without the old Neovim path.
if (( $+commands[fzf] )); then
  source <(fzf --zsh)
fi
