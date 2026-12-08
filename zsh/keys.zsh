bindkey -v
KEYTIMEOUT=10

# Insert mode keeps the usual editing keys.
bindkey -M viins '^?' backward-delete-char
bindkey -M viins '^H' backward-delete-char
bindkey -M viins '^W' backward-kill-word
bindkey -M viins '^A' beginning-of-line
bindkey -M viins '^E' end-of-line
bindkey -M viins "$terminfo[khome]" vi-beginning-of-line
bindkey -M viins "$terminfo[kend]" vi-end-of-line
bindkey -M viins "$terminfo[kdch1]" vi-delete-char

# Up/Down search history for what is already typed.
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
for m in viins vicmd; do
  bindkey -M $m '^[[A' up-line-or-beginning-search
  bindkey -M $m '^[[B' down-line-or-beginning-search
done

# `v` in normal mode edits the command line in nvim.
autoload -Uz edit-command-line
zle -N edit-command-line
bindkey -M vicmd v edit-command-line

# Cursor shape shows the mode: bar in insert, block in normal.
zle-keymap-select() {
  [[ $KEYMAP == vicmd ]] && print -n '\e[2 q' || print -n '\e[6 q'
}
zle-line-init() { print -n '\e[6 q' }
zle -N zle-keymap-select
zle -N zle-line-init

# `:` in normal mode would open zsh's widget-by-name prompt; a stray `:q` lands there.
bindkey -M vicmd -r ':'
