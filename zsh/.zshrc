# Interactive zsh. Machine-specific settings (work env vars, secrets) go in local/*.zsh,
# which git ignores.
ZCONF=${${(%):-%x}:A:h}

for f in options completion keys aliases venv prompt plugins; do
  source $ZCONF/$f.zsh
done
for f in $ZCONF/local/*.zsh(N); do
  source $f
done
unset f
