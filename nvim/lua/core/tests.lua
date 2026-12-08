-- Run pytest on the test under the cursor, its file, or the last run, in an Orca pane below this
-- nvim (bin/orca-pane). The pane is reused while it lives; its shell keeps the commands, so they
-- can be rerun or edited there too.
local M = {}

local pane, last

local function root()
  return require("core.worktree").root or vim.fn.getcwd()
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "tests" })
end

local function node_name(node, buf)
  local name = node:field("name")[1]
  return name and vim.treesitter.get_node_text(name, buf)
end

-- path::Class::test_name for the innermost test function or Test class around the cursor.
local function nearest_id()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.fs.relpath(root(), vim.api.nvim_buf_get_name(buf)) or vim.fn.expand("%:p")
  local ok, node = pcall(function()
    vim.treesitter.get_parser(buf):parse()
    return vim.treesitter.get_node({ bufnr = buf })
  end)
  local parts = {}
  while ok and node do
    local t = node:type()
    local name = (t == "function_definition" or t == "class_definition") and node_name(node, buf)
    if name and (#parts > 0 or name:match("^test") or name:match("^Test")) then
      if t == "class_definition" or #parts == 0 then
        table.insert(parts, 1, name)
      end
    end
    node = node:parent()
  end
  return #parts > 0 and (path .. "::" .. table.concat(parts, "::")) or path
end

local function run(target)
  last = target
  local cmd = "uv run pytest " .. vim.fn.shellescape(target)
  local function create()
    local handle = vim.env.ORCA_TERMINAL_HANDLE
    if not handle then
      notify("not in an Orca terminal: run `" .. cmd .. "` yourself", vim.log.levels.WARN)
      return
    end
    vim.system({ "orca-pane", handle, root(), cmd }, { text = true }, function(res)
      vim.schedule(function()
        if res.code ~= 0 then
          notify("could not open the test pane: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
        else
          pane = vim.trim(res.stdout)
        end
      end)
    end)
  end
  if not pane then
    return create()
  end
  vim.system({ "orca", "terminal", "send", "--terminal", pane, "--text", cmd, "--enter" }, {}, function(res)
    if res.code ~= 0 then
      vim.schedule(function()
        pane = nil
        create()
      end)
    end
  end)
end

function M.nearest() run(nearest_id()) end
function M.file() run(vim.fs.relpath(root(), vim.api.nvim_buf_get_name(0)) or vim.fn.expand("%:p")) end
function M.last()
  if last then run(last) else notify("no test run yet") end
end

vim.keymap.set("n", "<leader>tt", M.nearest, { desc = "Test under cursor" })
vim.keymap.set("n", "<leader>tf", M.file, { desc = "Tests in file" })
vim.keymap.set("n", "<leader>tl", M.last, { desc = "Rerun last test" })
require("which-key").add({ { "<leader>t", group = "test" } })

return M
