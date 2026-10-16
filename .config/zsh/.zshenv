export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export ZDOTDIR="$XDG_CONFIG_HOME/zsh"
export EDITOR="nvim"
export VISUAL="nvim"

if [[ -f $ZDOTDIR/.secrets.zsh ]]; then
  source "$ZDOTDIR/.secrets.zsh"
fi

[[ -f $HOME/.cargo/env ]] && source "$HOME/.cargo/env"
[[ -f $HOME/.vite-plus/env ]] && source "$HOME/.vite-plus/env"

[[ -r $ZDOTDIR/.zpath ]] && source "$ZDOTDIR/.zpath"

# Optional application CLIs are fallbacks.
typeset -a _dotfiles_fallback_paths=(
  /nix/var/nix/profiles/default/bin
  "$HOME/.lmstudio/bin"
  /Applications/Obsidian.app/Contents/MacOS
)

for _dotfiles_path in "${_dotfiles_fallback_paths[@]}"; do
  [[ -d $_dotfiles_path ]] && path+=("$_dotfiles_path")
done

unset _dotfiles_fallback_paths _dotfiles_path
export PATH
