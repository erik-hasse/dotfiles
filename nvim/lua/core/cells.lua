-- `# %%` cells run on the worktree's IPython kernel (bin/ipy starts it beside this nvim, in an
-- Orca pane; bin/cell talks to it). Output and plots show in that console.
local M = {}

local MARKER = "^# %%"

local function root()
  return require("core.worktree").root or vim.fn.getcwd()
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "cells" })
end

local function cell_range()
  local cur = vim.fn.line(".")
  local last = vim.fn.line("$")
  local start = cur
  while start > 1 and not vim.fn.getline(start):match(MARKER) do
    start = start - 1
  end
  if vim.fn.getline(start):match(MARKER) then
    start = start + 1
  end
  local stop = cur + 1
  while stop <= last and not vim.fn.getline(stop):match(MARKER) do
    stop = stop + 1
  end
  return start, stop - 1
end

local function send(lines)
  local code = table.concat(lines, "\n")
  if not code:match("%S") then
    return
  end
  vim.system({ "cell", "exec", root() }, { stdin = code .. "\n", text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        notify(vim.trim(res.stderr ~= "" and res.stderr or res.stdout), vim.log.levels.WARN)
        return
      end
      local ok, reply = pcall(vim.json.decode, res.stdout)
      if ok and reply.status == "error" then
        notify(("%s: %s"):format(reply.ename, reply.evalue), vim.log.levels.ERROR)
      end
    end)
  end)
end

function M.run_cell(move_next)
  local start, stop = cell_range()
  send(vim.api.nvim_buf_get_lines(0, start - 1, stop, false))
  if move_next then
    vim.api.nvim_win_set_cursor(0, { math.min(stop + 2, vim.fn.line("$")), 0 })
  end
end

function M.run_selection()
  local a, b = vim.fn.line("v"), vim.fn.line(".")
  if a > b then
    a, b = b, a
  end
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  send(vim.api.nvim_buf_get_lines(0, a - 1, b, false))
end

function M.run_line()
  send({ vim.api.nvim_get_current_line() })
end

function M.jump(dir)
  local flags = dir > 0 and "W" or "bW"
  if vim.fn.search(MARKER, flags) == 0 then
    vim.cmd(dir > 0 and "normal! G" or "normal! gg")
  end
end

-- Open the console in an Orca pane beside this nvim. Typed into the pane's shell, never
-- through --command or `exec` (#OrcaExec in bin/ov).
function M.start_console()
  local handle = vim.env.ORCA_TERMINAL_HANDLE
  if not handle then
    notify("not in an Orca terminal: run `ipy` in a terminal in " .. root(), vim.log.levels.WARN)
    return
  end
  vim.system({ "orca", "terminal", "split", "--terminal", handle, "--direction", "horizontal", "--json" },
    { text = true }, function(res)
      local ok, out = pcall(vim.json.decode, res.stdout or "")
      local term = ok and out.result and out.result.split and out.result.split.handle
      if not term then
        vim.schedule(function() notify("could not split the pane: " .. (res.stderr or ""), vim.log.levels.ERROR) end)
        return
      end
      vim.system({ "orca", "terminal", "send", "--terminal", term, "--text", " cd " .. vim.fn.shellescape(root()) .. " && ipy", "--enter" })
    end)
end

function M.interrupt()
  vim.system({ "cell", "interrupt", root() })
end

function M.variables()
  local res = vim.system({ "cell", "vars", root() }, { text = true }):wait()
  if res.code ~= 0 then
    notify(vim.trim(res.stderr), vim.log.levels.WARN)
    return
  end
  local items = {}
  for _, row in ipairs(vim.json.decode(res.stdout)) do
    row.text = row.name
    table.insert(items, row)
  end
  local cache = {}
  Snacks.picker({
    title = "Variables",
    items = items,
    layout = { preset = "default" },
    format = function(item)
      return {
        { item.name, "Identifier" },
        { " " .. item.type, "Type" },
        { item.size ~= "" and (" [" .. item.size .. "]") or "", "Number" },
        { "  " .. item.summary, "Comment" },
      }
    end,
    preview = function(ctx)
      local name = ctx.item.name
      if not cache[name] then
        local r = vim.system({ "cell", "repr", root(), name }, { text = true }):wait()
        cache[name] = vim.split(r.code == 0 and r.stdout or r.stderr, "\n")
      end
      ctx.preview:reset()
      ctx.preview:set_lines(cache[name])
      ctx.preview:set_title(name .. " : " .. ctx.item.type)
    end,
    confirm = function(picker, item)
      picker:close()
      vim.api.nvim_put({ item.name }, "c", true, true)
    end,
  })
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = "python",
  callback = function(args)
    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = args.buf, desc = desc })
    end
    map("n", "<leader>x", function() M.run_cell(false) end, "Run cell")
    map("n", "<leader>X", function() M.run_cell(true) end, "Run cell, go to next")
    map("x", "<leader>x", M.run_selection, "Run selection")
    map("n", "<leader>rl", M.run_line, "Run line")
    map("n", "<leader>rs", M.start_console, "Start console")
    map("n", "<leader>ri", M.interrupt, "Interrupt")
    map("n", "<leader>rv", M.variables, "Variables")
    map("n", "]c", function() M.jump(1) end, "Next cell")
    map("n", "[c", function() M.jump(-1) end, "Previous cell")
  end,
})

require("which-key").add({ { "<leader>r", group = "run (cells)" } })

return M
