-- `# %%` cells run on the worktree's IPython kernel (bin/ipy starts it beside this nvim, in an Orca
-- pane; bin/cell talks to it). Output and plots show in that console.
local M = {}

-- `# %%` and `#%%` both start a cell. Lua pattern for lines, Vim regex for search().
local MARKER = "^#%s*%%%%"
local MARKER_RE = [[^#\s*%%]]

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

-- Cells run one at a time, in the order sent. As in Jupyter, an error drops the cells queued
-- behind it.
local queue, running = {}, false

local function drop_queue(why)
  if #queue > 0 then
    notify(("%s: skipped %d queued cell(s)"):format(why, #queue), vim.log.levels.WARN)
  end
  queue = {}
end

local function pump()
  if running or #queue == 0 then
    return
  end
  running = true
  local code = table.remove(queue, 1)
  vim.system({ "cell", "exec", root() }, { stdin = code .. "\n", text = true }, function(res)
    vim.schedule(function()
      running = false
      if res.code ~= 0 then
        notify(vim.trim(res.stderr ~= "" and res.stderr or res.stdout), vim.log.levels.WARN)
        drop_queue("cell failed")
        return
      end
      local ok, reply = pcall(vim.json.decode, res.stdout)
      if ok and reply.status == "error" then
        notify(("%s: %s"):format(reply.ename, reply.evalue), vim.log.levels.ERROR)
        drop_queue(reply.ename)
      end
      pump()
    end)
  end)
end

local function send(lines)
  local code = table.concat(lines, "\n")
  if code:match("%S") then
    table.insert(queue, code)
    pump()
  end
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
  if vim.wo.diff then
    vim.cmd("normal! " .. vim.v.count1 .. (dir > 0 and "]c" or "[c"))
    return
  end
  local flags = dir > 0 and "W" or "bW"
  if vim.fn.search(MARKER_RE, flags) == 0 then
    vim.cmd(dir > 0 and "normal! G" or "normal! gg")
  end
end

-- Open the console in an Orca pane below this nvim (bin/orca-pane).
function M.start_console()
  local handle = vim.env.ORCA_TERMINAL_HANDLE
  if not handle then
    notify("not in an Orca terminal: run `ipy` in a terminal in " .. root(), vim.log.levels.WARN)
    return
  end
  vim.system({ "orca-pane", handle, root(), "ipy" }, { text = true }, function(res)
    if res.code ~= 0 then
      vim.schedule(function() notify("could not start the console: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR) end)
    end
  end)
end

function M.interrupt()
  drop_queue("interrupted")
  vim.system({ "cell", "interrupt", root() })
end

-- The variable list and previews wait for the kernel, which is busy while a cell runs.
local function ask(args, timeout_ms)
  local res = vim.system(vim.list_extend({ "cell" }, args), { text = true }):wait(timeout_ms)
  if res.code == 0 then
    return res.stdout
  end
  if res.signal ~= 0 or res.code == 124 then
    return nil, "the kernel is busy: wait for the running cell, or interrupt it (<leader>ri)"
  end
  return nil, vim.trim(res.stderr)
end

function M.variables()
  local out, err = ask({ "vars", root() }, 3000)
  if not out then
    notify(err, vim.log.levels.WARN)
    return
  end
  local items = {}
  for _, row in ipairs(vim.json.decode(out)) do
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
        local text, rerr = ask({ "repr", root(), name }, 3000)
        cache[name] = vim.split(text or rerr, "\n")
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
