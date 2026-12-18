local o = vim.opt

o.number = true
o.relativenumber = true
o.signcolumn = "yes"
o.cursorline = true
o.termguicolors = true
o.mouse = "a"
o.clipboard = "unnamedplus"
o.title = true

o.expandtab = true
o.shiftwidth = 4
o.tabstop = 4
o.softtabstop = 4

o.ignorecase = true
o.smartcase = true
o.inccommand = "split"

o.splitright = true
o.splitbelow = true
o.scrolloff = 5
o.sidescrolloff = 5
o.wrap = false

o.updatetime = 200
o.timeoutlen = 400
o.undofile = true
o.swapfile = false
o.confirm = true

o.wildmode = "longest:full,full"
o.completeopt = "menu,menuone,noselect"

o.sessionoptions = "buffers,curdir,folds,help,tabpages,winsize"
-- Folds follow the syntax tree (set per buffer with treesitter); files open with all unfolded,
-- and a closed fold shows its first line highlighted.
o.foldlevelstart = 99
o.foldtext = ""

vim.diagnostic.config({
  virtual_text = { spacing = 2, source = "if_many" },
  severity_sort = true,
  float = { border = "rounded", source = true },
})

-- Return to the last cursor position when reopening a file.
vim.api.nvim_create_autocmd("BufReadPost", {
  callback = function(args)
    local mark = vim.api.nvim_buf_get_mark(args.buf, '"')
    local lines = vim.api.nvim_buf_line_count(args.buf)
    if mark[1] > 0 and mark[1] <= lines and vim.bo[args.buf].filetype ~= "gitcommit" then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function() vim.hl.on_yank({ timeout = 150 }) end,
})

-- Orca's terminals run under its background "Orca Agents" app, and macOS lets only the
-- frontmost app pass focus on. So `open` loads a URL in Firefox but leaves it behind; ask
-- Firefox to come forward itself.
if vim.fn.has("mac") == 1 then
  local ui_open = vim.ui.open
  vim.ui.open = function(path, opt)
    local cmd, err = ui_open(path, opt)
    if cmd and path:match("^https?://") then
      vim.system({ "osascript", "-e", 'tell application id "org.mozilla.firefox" to activate' })
    end
    return cmd, err
  end
end
