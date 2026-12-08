export STARSHIP_CONFIG=$ZCONF/starship.toml
(( $+commands[starship] )) && eval "$(starship init zsh)"
