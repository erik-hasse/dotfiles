local map = vim.keymap.set
local pick = function(name, opts)
  return function() Snacks.picker[name](opts) end
end

-- Built in since nvim 0.11, kept here as a reminder:
--   K hover · gO document symbols · [d ]d diagnostics · <C-o>/<C-i> jump back/forward

map("n", "<Esc>", "<cmd>nohlsearch<CR>")
map({ "n", "x", "o" }, "s", function() require("flash").jump() end, { desc = "Flash jump" })
map({ "n", "x", "o" }, "S", function() require("flash").treesitter() end, { desc = "Flash select node" })

map("n", "<C-h>", "<C-w>h")
map("n", "<C-j>", "<C-w>j")
map("n", "<C-k>", "<C-w>k")
map("n", "<C-l>", "<C-w>l")

-- PyCharm's Cmd-[ / Cmd-] (Orca keeps Cmd). Shifted Ctrl reaches nvim through the kitty keyboard protocol.
map("n", "<C-S-h>", "<C-o>", { desc = "Jump back" })
map("n", "<C-S-l>", "<C-i>", { desc = "Jump forward" })

-- Code navigation through the picker, so a single result jumps and several open a list.
map("n", "gd", pick("lsp_definitions"), { desc = "Definition" })
map("n", "gD", pick("lsp_declarations"), { desc = "Declaration" })
map("n", "gr", pick("lsp_references"), { nowait = true, desc = "References" })
map("n", "gI", pick("lsp_implementations"), { desc = "Implementation" })
map("n", "gy", pick("lsp_type_definitions"), { desc = "Type definition" })

-- <leader>: find things.
map("n", "<leader><space>", pick("smart"), { desc = "Files (smart)" })
map("n", "<leader>/", pick("grep"), { desc = "Grep project" })
map({ "n", "x" }, "<leader>*", pick("grep_word"), { desc = "Grep word / selection" })
map("n", "<leader>,", pick("buffers"), { desc = "Buffers" })
map("n", "<leader>'", pick("resume"), { desc = "Resume last picker" })
map("n", "<leader>e", function() Snacks.explorer() end, { desc = "File tree" })

map("n", "<leader>ff", pick("files"), { desc = "Files" })
map("n", "<leader>fr", pick("recent", { filter = { cwd = true } }), { desc = "Recent files" })
map("n", "<leader>fs", pick("lsp_workspace_symbols"), { desc = "Symbol in project" })
map("n", "<leader>fo", pick("lsp_symbols"), { desc = "Symbol in file" })
map("n", "<leader>fj", pick("jumps"), { desc = "Jump list" })
map("n", "<leader>fd", pick("diagnostics_buffer"), { desc = "Diagnostics (file)" })
map("n", "<leader>fD", pick("diagnostics"), { desc = "Diagnostics (project)" })
map("n", "<leader>fh", pick("help"), { desc = "Help" })
map("n", "<leader>fk", pick("keymaps"), { desc = "Keymaps" })

-- <leader>g: git.
map("n", "<leader>gs", pick("git_status"), { desc = "Changed files" })
map("n", "<leader>gl", pick("git_log_file"), { desc = "Log of this file" })
map("n", "<leader>gb", function() require("gitsigns").blame_line({ full = true }) end, { desc = "Blame line" })
map("n", "<leader>gp", function() require("gitsigns").preview_hunk() end, { desc = "Preview hunk" })
map("n", "]h", function() require("gitsigns").nav_hunk("next") end, { desc = "Next hunk" })
map("n", "[h", function() require("gitsigns").nav_hunk("prev") end, { desc = "Previous hunk" })

-- <leader>c: code.
-- gr above takes the gr prefix, which hides the built-in grn and gra.
map("n", "<leader>cr", vim.lsp.buf.rename, { desc = "Rename symbol" })
map({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, { desc = "Code action" })
map("n", "<leader>cf", function() vim.lsp.buf.format() end, { desc = "Format (ruff)" })
map("n", "<leader>cd", vim.diagnostic.open_float, { desc = "Diagnostic under cursor" })

require("which-key").add({
  { "<leader>f", group = "find" },
  { "<leader>g", group = "git" },
  { "<leader>c", group = "code" },
})
