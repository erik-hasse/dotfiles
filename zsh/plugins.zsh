# Order matters: fzf-tab after compinit, syntax highlighting last.
_brew=/opt/homebrew/share

source <(fzf --zsh)                     # Ctrl-R history, Ctrl-T files, Alt-C directories
source ~/.local/share/zsh/plugins/fzf-tab/fzf-tab.plugin.zsh
eval "$(zoxide init zsh)"               # z <part of a path>, zi to pick

source $_brew/zsh-autosuggestions/zsh-autosuggestions.zsh
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
bindkey -M viins '^F' autosuggest-accept

source $_brew/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets)
unset _brew
