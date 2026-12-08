-- One nvim per git worktree (##WorktreeNvim). The first nvim started in a worktree listens on a
-- socket named after the worktree root and records its Orca terminal handle beside it, so
-- `ov` and `v` (~/.local/bin) can open files in it and switch Orca to its tab. Its buffers are
-- saved as a session on exit and restored on the next start without file arguments, so `:wq`
-- loses nothing. An nvim started with files (git's editor, zsh's edit-command-line) is not the
-- worktree's: it would save its one file over the session. `v` marks the one it starts.
local M = {}

local function worktree_root()
  local out = vim.fn.systemlist({ "git", "-C", vim.fn.getcwd(), "rev-parse", "--show-toplevel" })
  if vim.v.shell_error ~= 0 or not out[1] then
    return nil
  end
  return out[1]
end

local root = worktree_root()
if not root then
  return M
end

local key = vim.fn.sha256(root):sub(1, 16)
local state = vim.fn.stdpath("state")
local sock = state .. "/sock/" .. key .. ".sock"
local handle_file = state .. "/sock/" .. key .. ".handle"
local session = state .. "/sessions/" .. key .. ".vim"
vim.fn.mkdir(state .. "/sock", "p")
vim.fn.mkdir(state .. "/sessions", "p")

local function socket_alive(path)
  local ok, chan = pcall(vim.fn.sockconnect, "pipe", path, { rpc = true })
  if ok and chan > 0 then
    vim.fn.chanclose(chan)
    return true
  end
  return false
end

local claim = vim.fn.argc() == 0 or vim.env.NVIM_WORKTREE_OWNER == "1"
vim.env.NVIM_WORKTREE_OWNER = nil

local owner = false
if claim and vim.uv.fs_stat(sock) and not socket_alive(sock) then
  os.remove(sock)
end
if claim and not vim.uv.fs_stat(sock) then
  owner = pcall(vim.fn.serverstart, sock)
end

if owner then
  local handle = vim.env.ORCA_TERMINAL_HANDLE
  if handle then
    vim.fn.writefile({ handle }, handle_file)
  else
    os.remove(handle_file)
  end
  vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      os.remove(handle_file)
      -- Drop special buffers before saving so the session holds only real files.
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].buftype ~= "" then
          pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
      end
      vim.cmd("silent! mksession! " .. vim.fn.fnameescape(session))
    end,
  })
  vim.api.nvim_create_autocmd("VimEnter", {
    nested = true,
    callback = function()
      if vim.fn.argc() == 0 and vim.uv.fs_stat(session) then
        vim.cmd("silent! source " .. vim.fn.fnameescape(session))
      end
    end,
  })
end

-- Called over the socket by `ov`: open a file at a line and column.
function _G.OrcaOpen(path, line, col)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  if line and line > 0 then
    pcall(vim.api.nvim_win_set_cursor, 0, { line, math.max((col or 1) - 1, 0) })
    vim.cmd("normal! zz")
  end
  return ""
end

M.root, M.sock, M.owner = root, sock, owner
return M
