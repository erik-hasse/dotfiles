-- Plugins are managed by nvim's built-in vim.pack; :lua vim.pack.update() updates them.
vim.pack.add({
  "https://github.com/maxmx03/solarized.nvim",
  "https://github.com/folke/snacks.nvim",
  "https://github.com/folke/which-key.nvim",
  "https://github.com/folke/flash.nvim",
  "https://github.com/lewis6991/gitsigns.nvim",
  { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "main" },
  { src = "https://github.com/saghen/blink.cmp", version = vim.version.range("1.*") },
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
})

require("which-key").setup({ preset = "helix", delay = 300 })
require("flash").setup({})
require("gitsigns").setup({})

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
    end
  end,
})
