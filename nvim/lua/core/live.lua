-- Live files: a buffer that an agent and you both edit while it stays open. An agent's write
-- reloads the buffer at once; your change is saved as soon as you leave insert mode or change
-- text in normal mode. A save never overwrites a newer version on disk: if the file changed
-- since the buffer last read it, the save is skipped, the buffer reloads, and you redo the edit.
-- The agent side is safe because Claude Code's Edit refuses a file that changed since its Read.
local M = {}

-- Files that are always live. Add others with :Live.
M.patterns = { vim.fn.expand("~/work/pm/BOARD.md") }

local watchers = {}

local function disk_mtime(path)
  local st = vim.uv.fs_stat(path)
  return st and (st.mtime.sec * 1e9 + st.mtime.nsec) or nil
end

local function reload(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent! checktime")
  end)
end

-- Watches the directory, not the file: an atomic write replaces the file, which ends a watch on it.
local function watch(buf, path)
  local w = vim.uv.new_fs_event()
  local name = vim.fs.basename(path)
  w:start(vim.fs.dirname(path), {}, vim.schedule_wrap(function(err, fname)
    if not err and (fname == nil or fname == name) then
      reload(buf)
    end
  end))
  watchers[buf] = w
end

local function save(buf)
  local b = vim.b[buf]
  if not vim.bo[buf].modified then
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  if disk_mtime(path) ~= b.live_mtime then
    vim.notify("Live file changed on disk; reloaded it. Redo your last edit.", vim.log.levels.WARN)
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent edit!")
    end)
    return
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent noautocmd write")
  end)
  b.live_mtime = disk_mtime(path)
end

-- Opens a markdown link on the current line: the one under the cursor, else the first link to a
-- local file (a review note on the board), else the first link. Files open in a split beside the
-- live file; URLs in the browser.
function M.open_link()
  local line, col = vim.api.nvim_get_current_line(), vim.fn.col(".")
  local links = {}
  for s, target, e in line:gmatch("()%[[^%]]*%]%(([^)%s]+)%)()") do
    table.insert(links, { s = s, e = e, target = target })
  end
  local pick
  for _, l in ipairs(links) do
    if col >= l.s and col < l.e then
      pick = l
    end
  end
  for _, l in ipairs(links) do
    pick = pick or (l.target:sub(1, 1) == "/" and l or nil)
  end
  pick = pick or links[1]
  if not pick then
    return
  end
  if pick.target:match("^%a[%w+.-]*://") then
    vim.ui.open(pick.target)
  else
    vim.cmd("vsplit " .. vim.fn.fnameescape(vim.fn.expand(pick.target)))
  end
end

-- Opens a chat with the agent that wrote the review for the PR on this line (the first PR link; a
-- stack shares one), in a new Orca terminal tab beside this one. `pr-chat` resumes that session.
function M.chat()
  local url = vim.api.nvim_get_current_line():match("(https://github%.com/[^)%s]+/pull/%d+)")
  if not url then
    return vim.notify("No PR on this line")
  end
  vim.system({ "pr-chat", "--check", url }, { text = true }, vim.schedule_wrap(function(r)
    if r.code ~= 0 then
      return vim.notify(vim.trim(r.stderr or "pr-chat failed"), vim.log.levels.WARN)
    end
    local name = (url:match("/([^/]+)/pull/") or "") .. "#" .. (url:match("(%d+)$") or "")
    vim.system({
      "orca", "terminal", "create", "--worktree", "path:" .. vim.fs.normalize(vim.env.WORK_HOME or "~/work"), "--title", "chat " .. name,
      "--command", " pr-chat " .. url, "--focus", "--json",
    }, { text = true }, vim.schedule_wrap(function(o)
      if o.code ~= 0 then
        vim.notify("orca terminal create failed: " .. vim.trim(o.stderr or ""), vim.log.levels.ERROR)
      end
    end))
  end))
end

function M.enable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.b[buf].live then
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  vim.b[buf].live = true
  vim.b[buf].live_mtime = disk_mtime(path)
  vim.bo[buf].autoread = true
  watch(buf, path)
  local group = vim.api.nvim_create_augroup("live_" .. buf, {})
  -- Live files are read at a glance: wrap long lines at word boundaries, indented under the item.
  local function wrap()
    vim.wo.wrap, vim.wo.linebreak, vim.wo.breakindent = true, true, true
  end
  if vim.api.nvim_get_current_buf() == buf then
    wrap()
  end
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, buffer = buf, callback = wrap })
  vim.keymap.set("n", "<CR>", M.open_link, { buffer = buf, desc = "Open the review or link on this line" })
  vim.keymap.set("n", "<leader>va", M.chat, { buffer = buf, desc = "Chat with this line's review agent" })
  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged" }, {
    group = group, buffer = buf, callback = function() save(buf) end,
  })
  -- A reload from disk (agent write) or a :write: remember the version the buffer now matches.
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileChangedShellPost" }, {
    group = group, buffer = buf, callback = function() vim.b[buf].live_mtime = disk_mtime(path) end,
  })
  -- The disk changed while you had an unsaved edit: keep the agent's version.
  vim.api.nvim_create_autocmd("FileChangedShell", {
    group = group, buffer = buf,
    callback = function()
      if vim.bo[buf].modified then
        vim.notify("Live file changed on disk; your unsaved edit was dropped. Redo it.", vim.log.levels.WARN)
      end
      vim.v.fcs_choice = "reload"
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group, buffer = buf,
    callback = function()
      if watchers[buf] then
        watchers[buf]:stop()
        watchers[buf] = nil
      end
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
end

vim.api.nvim_create_autocmd("BufReadPost", {
  group = vim.api.nvim_create_augroup("live_files", {}),
  callback = function(ev)
    local name = vim.api.nvim_buf_get_name(ev.buf)
    for _, p in ipairs(M.patterns) do
      if name == p then
        M.enable(ev.buf)
      end
    end
  end,
})

vim.api.nvim_create_user_command("Live", function() M.enable() end,
  { desc = "Reload this file when it changes on disk and save each edit at once" })

vim.keymap.set("n", "<leader>vb", function()
  vim.cmd("edit " .. vim.fn.fnameescape(M.patterns[1]))
end, { desc = "PM board" })

return M
