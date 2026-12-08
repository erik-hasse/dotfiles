-- Python tools come from the project's own .venv, so the editor matches the versions CI pins.
local function venv_or(root, tool, fallback)
  local bin = root and (root .. "/.venv/bin/" .. tool)
  if bin and vim.uv.fs_stat(bin) then
    return { bin }
  end
  return fallback
end

local function project_cmd(tool, args, fallback)
  return function(dispatchers, config)
    local cmd = vim.list_extend(venv_or(config.root_dir, tool, fallback), args)
    return vim.lsp.rpc.start(cmd, dispatchers, { cwd = config.root_dir })
  end
end

local python_root = { "uv.lock", ".git" }

vim.lsp.config("ty", {
  cmd = project_cmd("ty", { "server" }, { "uvx", "ty" }),
  filetypes = { "python" },
  root_markers = python_root,
})

vim.lsp.config("ruff", {
  cmd = project_cmd("ruff", { "server" }, { "uvx", "ruff" }),
  filetypes = { "python" },
  root_markers = python_root,
  -- ty owns hover; ruff only adds lint diagnostics and code actions.
  on_attach = function(client) client.server_capabilities.hoverProvider = false end,
})

vim.lsp.enable({ "ty", "ruff" })

-- Sort imports and format with ruff on save, in projects that configure ruff: elsewhere its
-- defaults would restyle files nobody asked to change. <leader>cF turns it off for the
-- session; `:noautocmd w` saves once without it.
local function ruff_configured(root)
  if not root then
    return false
  end
  for _, name in ipairs({ "ruff.toml", ".ruff.toml" }) do
    if vim.uv.fs_stat(root .. "/" .. name) then
      return true
    end
  end
  local ok, lines = pcall(vim.fn.readfile, root .. "/pyproject.toml")
  return ok and vim.iter(lines):any(function(l) return l:match("^%[tool%.ruff") ~= nil end)
end

local function organize_imports(client, buf)
  local params = {
    textDocument = { uri = vim.uri_from_bufnr(buf) },
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
    context = { only = { "source.organizeImports.ruff" }, diagnostics = {} },
  }
  local res = client:request_sync("textDocument/codeAction", params, 2000, buf)
  for _, action in ipairs(res and res.result or {}) do
    if not action.edit then
      local resolved = client:request_sync("codeAction/resolve", action, 2000, buf)
      action = resolved and resolved.result or action
    end
    if action.edit then
      vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
    end
  end
end

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client or client.name ~= "ruff" or not ruff_configured(client.root_dir) then
      return
    end
    local buf = args.buf
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = vim.api.nvim_create_augroup("ruff_on_save_" .. buf, { clear = true }),
      buffer = buf,
      callback = function()
        if vim.g.no_format_on_save then
          return
        end
        organize_imports(client, buf)
        vim.lsp.buf.format({ bufnr = buf, id = client.id, timeout_ms = 2000 })
      end,
    })
  end,
})

vim.keymap.set("n", "<leader>cF", function()
  vim.g.no_format_on_save = not vim.g.no_format_on_save
  vim.notify("format on save " .. (vim.g.no_format_on_save and "off" or "on"))
end, { desc = "Toggle format on save" })
