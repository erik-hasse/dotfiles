typeset -U path fpath
path=(~/.local/bin ~/bin ~/.cargo/bin $path)
fpath=(~/.local/share/zsh/site-functions $fpath)

export EDITOR=nvim
export VISUAL=nvim
export LESS='-R -i'

export LESS_TERMCAP_md=$'\E[34m'     # man: section headers, blue
export LESS_TERMCAP_us=$'\E[36m'     # man: emphasis, cyan
export LESS_TERMCAP_so=$'\E[07;33m'  # less: search hits
export LESS_TERMCAP_me=$'\E[0m' LESS_TERMCAP_ue=$'\E[0m' LESS_TERMCAP_se=$'\E[0m'

(( $+commands[gdircolors] )) && eval "$(gdircolors ~/.dircolors)"

[[ -t 0 ]] && stty stop undef
unsetopt beep flow_control
setopt auto_cd extended_glob interactive_comments
setopt correct                # "did you mean …?" for mistyped commands

autoload -Uz zmv zcalc
REPORTTIME=10

HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000
setopt extended_history       # timestamps
setopt share_history          # every tab sees every tab's commands at once
setopt hist_ignore_dups hist_expire_dups_first
setopt hist_ignore_space      # a leading space keeps a command out of history
setopt hist_verify            # !! and friends expand for review instead of running

# Long or multi-line commands (usually pasted from an agent) stay in this tab's history only:
# returning 2 keeps an entry in memory without writing it to $HISTFILE.
zshaddhistory() {
  local cmd=${1%$'\n'}
  (( ${#cmd} > 300 )) || [[ $cmd == *$'\n'* ]] && return 2
  return 0
}
