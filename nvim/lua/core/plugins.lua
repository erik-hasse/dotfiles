-- Plugins are managed by nvim's built-in vim.pack; :lua vim.pack.update() updates them.
vim.pack.add({
  "https://github.com/maxmx03/solarized.nvim",
  "https://github.com/folke/snacks.nvim",
  "https://github.com/folke/which-key.nvim",
  "https://github.com/folke/flash.nvim",
  "https://github.com/lewis6991/gitsigns.nvim",
  { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "main" },
  { src = "https://github.com/saghen/blink.cmp", version = vim.version.range("1.*") },
  "https://github.com/windwp/nvim-autopairs",
  "https://github.com/MeanderingProgrammer/render-markdown.nvim",
  "https://github.com/nvim-mini/mini.icons",
}, { confirm = false })

require("solarized").setup({})
vim.o.background = "dark"
vim.cmd.colorscheme("solarized")

require("snacks").setup({
  picker = { enabled = true },
  input = { enabled = true },
  -- ASCII icons: nvim and Orca's terminal disagree on the width of symbols like ⚠, which
  -- garbles the line after them.
  notifier = { enabled = true, icons = { error = "E", warn = "W", info = "I", debug = "D", trace = "T" } },
  bigfile = { enabled = true },
  words = { enabled = true },
  -- Opaque notifications: with Snacks' default winblend = 5, Orca's terminal draws the text under
  -- the popup in its blank cells, so a message reads as letters interleaved with the code behind it.
  styles = { notification = { wo = { winblend = 0 } } },
})

require("which-key").setup({ preset = "helix", delay = 300 })
require("flash").setup({})
require("gitsigns").setup({})
-- Markdown drawn in place in normal mode (headings, tables, code blocks, checkboxes); the
-- cursor's line shows as typed. Its icons, and mini.icons' file icons in pickers and the tree,
-- need a Nerd Font (Orca's terminal font: JetBrainsMono Nerd Font Mono).
require("mini.icons").setup()
require("render-markdown").setup({
  heading = { sign = false },
  code = { sign = false },
})

-- Typing an opener inserts its closer; typing the closer when it is next steps over it.
-- Python's triple quotes pair too. check_ts: no pairing inside strings and comments.
local autopairs = require("nvim-autopairs")
autopairs.setup({ check_ts = true })
-- Closing a triple-quoted string steps over the closers already there. The plugin decides by
-- quote parity, which fails inside `"""`: with `"""doc""|"` the next `"` would insert, or open a
-- new triple pair. Step over when the quotes before the cursor and the run after it make three.
for _, q in ipairs({ '"', "'" }) do
  for _, rule in ipairs(autopairs.get_rules(q:rep(3))) do
    table.insert(rule.pair_cond, 1, function(opts)
      if opts.next_char == q then
        return false
      end
    end)
  end
  for _, rule in ipairs(autopairs.get_rules(q)) do
    table.insert(rule.move_cond, 1, function(opts)
      if vim.bo.filetype ~= "python" or opts.next_char ~= q then
        return nil
      end
      local before = #opts.line:sub(1, opts.col - 1):match(q .. "*$")
      local after = #opts.line:sub(opts.col):match("^" .. q .. "*")
      if before + after == 3 then
        return true
      end
    end)
  end
end

require("blink.cmp").setup({
  -- Ctrl-j/k move through the menu (plain j/k have to type); Enter accepts, as in PyCharm.
  -- Accepting a ty suggestion for a name not yet imported also adds its import.
  keymap = {
    preset = "default",
    ["<C-j>"] = { "select_next", "fallback" },
    ["<C-k>"] = { "select_prev", "fallback" },
    ["<CR>"] = { "accept", "fallback" },
  },
  fuzzy = { implementation = "lua" },
  completion = { documentation = { auto_show = true } },
  signature = { enabled = true },
})

local ts_languages = {
  "python", "lua", "bash", "sql", "json", "yaml", "toml", "jsonnet",
  "markdown", "markdown_inline", "dockerfile", "clojure", "hcl",
  "vim", "vimdoc", "query", "diff", "gitcommit",
}
require("nvim-treesitter").install(ts_languages)
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    if pcall(vim.treesitter.start, args.buf) then
      vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
      vim.wo[0][0].foldmethod = "expr"
      vim.wo[0][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
    end
  end,
})
