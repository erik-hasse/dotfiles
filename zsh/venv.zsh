# On cd, activate the nearest .venv at or above the current directory, and deactivate the one
# activated that way before, so python, pytest and ty in the shell are the ones nvim's LSP uses.
# A venv activated by hand is left alone. VENV_AUTO is exported so child shells know the
# inherited VIRTUAL_ENV was automatic.
_venv_auto() {
  local dir=$PWD want=
  while [[ $dir != / && $dir != $HOME ]]; do
    [[ -x $dir/.venv/bin/python ]] && { want=$dir/.venv; break }
    dir=${dir:h}
  done
  [[ -n ${VIRTUAL_ENV:-} && $VIRTUAL_ENV != ${VENV_AUTO:-} ]] && return
  [[ $want == ${VIRTUAL_ENV:-} ]] && return
  if [[ -n ${VENV_AUTO:-} ]]; then
    path=(${path:#$VENV_AUTO/bin})
    unset VIRTUAL_ENV VENV_AUTO
  fi
  if [[ -n $want ]]; then
    export VIRTUAL_ENV=$want VENV_AUTO=$want
    path=($want/bin $path)
  fi
}
autoload -Uz add-zsh-hook
add-zsh-hook chpwd _venv_auto
_venv_auto
