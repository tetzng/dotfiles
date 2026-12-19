# Native shell editing and a shared, read-only context collector.
bindkey -v
setopt prompt_percent
unsetopt prompt_subst prompt_bang
export VIRTUAL_ENV_DISABLE_PROMPT=1
RPROMPT=''

zmodload zsh/datetime
zmodload zsh/parameter
typeset -g _dotfiles_prompt_body='' _dotfiles_prompt_indicator=''
typeset -g _dotfiles_prompt_last_status=0
typeset -gi _dotfiles_prompt_duration=0
typeset -F _dotfiles_prompt_started=0

_dotfiles_prompt_render() {
  local symbol='❯' color=32
  (( _dotfiles_prompt_last_status != 0 )) && color=31
  if [[ ${KEYMAP:-viins} == vicmd ]]; then
    symbol='❮'
    color=32
    (( ${REGION_ACTIVE:-0} != 0 )) && color=33
  fi
  _dotfiles_prompt_indicator="%{"$'\e'"[1;${color}m%}${symbol}%{"$'\e'"[0m%} "
  PROMPT="${_dotfiles_prompt_body}${_dotfiles_prompt_indicator}"
}

_dotfiles_prompt_preexec() {
  _dotfiles_prompt_started=$EPOCHREALTIME
}

_dotfiles_prompt_capture() {
  _dotfiles_prompt_last_status=$?
  _dotfiles_prompt_duration=0
  if (( _dotfiles_prompt_started > 0 )); then
    (( _dotfiles_prompt_duration = (EPOCHREALTIME - _dotfiles_prompt_started) * 1000 ))
  fi
  _dotfiles_prompt_started=0
  return 0
}

_dotfiles_prompt_precmd() {
  local body helper="${XDG_CONFIG_HOME:-$HOME/.config}/prompt/bin/dotfiles-prompt"
  local job_count=${#jobstates}
  if [[ -x $helper ]] &&
     body=$(DOTFILES_PROMPT_WIDTH="$COLUMNS" DOTFILES_PROMPT_STATUS="$_dotfiles_prompt_last_status" "$helper" --shell zsh --path "$PWD" \
              --duration "$_dotfiles_prompt_duration" --jobs "$job_count" 2>/dev/null) &&
     [[ -n $body ]]; then
    _dotfiles_prompt_body=$body
  else
    _dotfiles_prompt_body='%B%F{cyan}%~%f%b '$'\n'
  fi
  _dotfiles_prompt_render
}

_dotfiles_prompt_mode_redraw() {
  local previous=$_dotfiles_prompt_indicator
  _dotfiles_prompt_render
  [[ $previous == $_dotfiles_prompt_indicator ]] || zle reset-prompt
  return 0
}

autoload -Uz add-zsh-hook add-zle-hook-widget
add-zsh-hook preexec _dotfiles_prompt_preexec
# Capture status before integrations, but collect versions after mise updates PATH.
precmd_functions=(
  _dotfiles_prompt_capture
  ${precmd_functions:#_dotfiles_prompt_capture}
)
precmd_functions=(${precmd_functions:#_dotfiles_prompt_precmd} _dotfiles_prompt_precmd)
add-zle-hook-widget line-init _dotfiles_prompt_mode_redraw
add-zle-hook-widget keymap-select _dotfiles_prompt_mode_redraw
add-zle-hook-widget line-pre-redraw _dotfiles_prompt_mode_redraw
_dotfiles_prompt_render
