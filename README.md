# dotfiles

macOS: zsh, Neovim, git.

```sh
./install.sh                 # symlink into $HOME
brew bundle --file Brewfile  # tools the configs use
git clone --depth 1 https://github.com/Aloxaf/fzf-tab ~/.local/share/zsh/plugins/fzf-tab
```

- `zsh/`: `~/.config/zsh` (`~/.zshenv` sets `ZDOTDIR`). Put machine-specific settings in
  `zsh/local/*.zsh`, which git ignores; secrets come from the Keychain, never from a file here.
- `nvim/`: `~/.config/nvim`. Plugins install on first start through `vim.pack`, pinned by
  `nvim-pack-lock.json`. Python tools (ty, ruff) come from each project's `.venv`.
- `karabiner/`: `~/.config/karabiner`, linked as a folder because Karabiner rewrites its file.
  Caps Lock is Esc when tapped, Ctrl when held; Shift+Caps Lock is Caps Lock.
- `bin/ov`: open `file:line` in the current git worktree's Neovim, from an agent (`ov`) or
  a shell (`v`). Built for the Orca terminal app.
