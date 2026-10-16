# Added by OrbStack: command-line tools and integration
source ~/.orbstack/shell/init.zsh 2>/dev/null || :

# Set PATH, MANPATH, etc., for Homebrew in login shells.
if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# Homebrew's path_helper changes the order, so restore our preferred paths.
[[ -r $ZDOTDIR/.zpath ]] && source "$ZDOTDIR/.zpath"

# Shims also cover non-interactive login shells.
if [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate zsh --shims)"
fi
