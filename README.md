# dotfiles

macOS: zsh, Neovim, git.

```sh
./install.sh   # symlink into $HOME, clone fzf-tab, brew bundle the tools the configs use
```

- `zsh/`: `~/.config/zsh` (`~/.zshenv` sets `ZDOTDIR`). Put machine-specific settings in
  `zsh/local/*.zsh`, which git ignores; secrets come from the Keychain, never from a file here.
- `nvim/`: `~/.config/nvim`. Plugins install on first start through `vim.pack`, pinned by
  `nvim-pack-lock.json`. Python tools (ty, ruff) come from each project's `.venv`.
- `karabiner/`: `~/.config/karabiner`, linked as a folder because Karabiner rewrites its file.
  Caps Lock is Esc when tapped, Ctrl when held; both Shifts together toggle Caps Lock.
- `orca/keybindings.json`: `~/.orca/keybindings.json`. Cmd+1–9 switch tabs, Ctrl+1–9 worktrees.
  Orca keeps its other settings in app state, so set these by hand: Settings → Browser →
  Terminal link actions: *Leave to terminal* (clicks reach nvim); terminal font:
  `JetBrainsMono Nerd Font Mono`.
- `bin/workdir`: print (and create) `~/work/<repo>/<topic>`, the shared folder for a branch's
  plans, notes, review comments and tours. `nvim/lua/core/review.lua` reads and writes there.
- `bin/ov`: open `file:line` in the current git worktree's Neovim, from an agent (`ov`) or
  a shell (`v`). Built for the Orca terminal app.
