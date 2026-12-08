-- Clicking a file path or URL in a file opens it: a path in this nvim (at its `:line[:col]`), a URL
-- in the browser. Orca's own link handling is off ("Leave to terminal") so the click reaches nvim.
-- A click on anything else only moves the cursor; a drag still selects.
local M = {}

local STOP = "[%s\"'`<>()%[%]{},;|]"

local function token_at(line, col)
  if col > #line or line:sub(col, col):match(STOP) then
    return nil
  end
  local s, e = col, col
  while s > 1 and not line:sub(s - 1, s - 1):match(STOP) do
    s = s - 1
  end
  while e < #line and not line:sub(e + 1, e + 1):match(STOP) do
    e = e + 1
  end
  return (line:sub(s, e):gsub("[.,:]+$", ""))
end

-- The destination of a markdown [text](target) that the cursor is on, text or target.
local function markdown_target(line, col)
  local init = 1
  while true do
    local s, _, target, e = line:find("%[[^%]]*%]%(([^)%s]+)[^)]*%)()", init)
    if not s then
      return nil
    end
    if col >= s and col < e then
      return target
    end
    init = e
  end
end

local function resolve(path)
  path = vim.fs.normalize(path)
  local candidates = { path }
  if not path:match("^/") then
    candidates = {
      vim.fn.getcwd() .. "/" .. path,
      vim.fn.expand("%:p:h") .. "/" .. path,
    }
  end
  for _, p in ipairs(candidates) do
    if vim.fn.filereadable(p) == 1 then
      return vim.fn.fnamemodify(p, ":p")
    end
  end
end

-- Opens what the cursor is on; returns false when it is neither a URL nor an existing file.
function M.open_under_cursor()
  local line, col = vim.api.nvim_get_current_line(), vim.fn.col(".")
  local target = markdown_target(line, col) or token_at(line, col)
  if not target or target == "" then
    return false
  end
  if target:match("^%a[%w+.-]*://") then
    vim.ui.open(target)
    return true
  end
  local path, lnum, cnum = target:match("^(.-):(%d+):?(%d*)$")
  path = path or target:gsub("#L(%d+)$", "")
  lnum = lnum or target:match("#L(%d+)$")
  local file = resolve(path)
  if not file then
    return false
  end
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  if lnum then
    local col0 = math.max((tonumber(cnum) or 1) - 1, 0)
    pcall(vim.api.nvim_win_set_cursor, 0, { tonumber(lnum), col0 })
    vim.cmd("normal! zz")
  end
  return true
end

vim.keymap.set("n", "<LeftRelease>", function()
  if vim.bo.buftype == "" or vim.bo.buftype == "help" then
    M.open_under_cursor()
  end
end, { desc = "Open the path or URL clicked" })

return M
