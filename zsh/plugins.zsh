# Order matters: fzf-tab after compinit, syntax highlighting last. Each one is skipped until
# `brew bundle` and install.sh have put it in place.
_brew=/opt/homebrew/share
_fzf_tab=~/.local/share/zsh/plugins/fzf-tab/fzf-tab.plugin.zsh

(( $+commands[fzf] )) && source <(fzf --zsh)       # Ctrl-R history, Ctrl-T files, Alt-C directories
[[ -r $_fzf_tab ]] && source $_fzf_tab
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"  # z <part of a path>, zi to pick

if [[ -r $_brew/zsh-autosuggestions/zsh-autosuggestions.zsh ]]; then
  source $_brew/zsh-autosuggestions/zsh-autosuggestions.zsh
  ZSH_AUTOSUGGEST_STRATEGY=(history completion)
  bindkey -M viins '^F' autosuggest-accept
fi

if [[ -r $_brew/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]]; then
  source $_brew/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
  ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets)
fi
unset _brew _fzf_tab
