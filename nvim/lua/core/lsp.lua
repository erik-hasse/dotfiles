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
