#!/bin/zsh
# Link these dotfiles into $HOME. Safe to rerun: an existing file that is not already the
# right link is moved to <name>.pre-dotfiles first.
set -euo pipefail
repo=${0:A:h}

link() {
  local src=$repo/$1 dest=$2
  mkdir -p ${dest:h}
  if [[ -L $dest && ${dest:A} == ${src:A} ]]; then
    return
  fi
  if [[ -e $dest || -L $dest ]]; then
    mv $dest $dest.pre-dotfiles
    print "moved old $dest to $dest.pre-dotfiles"
  fi
  ln -s $src $dest
  print "linked $dest"
}

link zsh/zshenv      ~/.zshenv
link zsh             ~/.config/zsh
link nvim            ~/.config/nvim
link gitconfig       ~/.gitconfig
link git/ignore      ~/.config/git/ignore
link dircolors       ~/.dircolors
link karabiner       ~/.config/karabiner
link orca/keybindings.json ~/.orca/keybindings.json
link bin/ov          ~/.local/bin/ov
link bin/ov          ~/.local/bin/v
link bin/ipy         ~/.local/bin/ipy
link bin/cell        ~/.local/bin/cell
link bin/orca-pane   ~/.local/bin/orca-pane
link bin/workdir     ~/.local/bin/workdir
link bin/claude-send ~/.local/bin/claude-send
link bin/orca-jump   ~/.local/bin/orca-jump
link bin/codex-state ~/.local/bin/codex-state
link bin/neon-job    ~/.local/bin/neon-job
link ipython/ipython_config.py        ~/.ipython/profile_default/ipython_config.py
link jupyter/jupyter_console_config.py ~/.jupyter/jupyter_console_config.py

# With ZDOTDIR set, zsh no longer reads these.
for f in ~/.zshrc ~/.zprofile; do
  [[ -e $f && ! -L $f ]] && mv $f $f.pre-dotfiles && print "moved unused $f to $f.pre-dotfiles"
done

fzf_tab=~/.local/share/zsh/plugins/fzf-tab
[[ -d $fzf_tab ]] || git clone --depth 1 https://github.com/Aloxaf/fzf-tab $fzf_tab

if (( $+commands[brew] )); then
  brew bundle --file $repo/Brewfile
else
  print "Install Homebrew, then rerun this script for the tools in the Brewfile"
fi
