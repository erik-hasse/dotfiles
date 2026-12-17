-- Live files: a buffer that an agent and you both edit while it stays open. An agent's write
-- reloads the buffer at once, unless you are typing or have an unsaved change: then the buffer
-- stays as it is. Your change is saved as soon as you leave insert mode or change text in normal
-- mode. If the file changed on disk meanwhile, the save merges your edits with the agent's
-- (git merge-file against the version you both started from), so neither is lost. On a
-- conflict the buffer gets conflict markers and is not saved until you resolve them.
-- The agent side is safe because Claude Code's Edit refuses a file that changed since its Read.
local M = {}

-- Files that are always live. Add others with :Live.
M.patterns = { vim.fn.expand("~/work/pm/BOARD.md") }

local watchers = {}
local bases = {} -- buf -> the lines that the buffer and the disk last agreed on
local pending = {} -- buf -> an agent's write waits until you stop typing

local function disk_mtime(path)
  local st = vim.uv.fs_stat(path)
  return st and (st.mtime.sec * 1e9 + st.mtime.nsec) or nil
end

-- You are typing in the buffer, or it has a change not yet saved: an agent's write must not
-- replace it under you.
local function busy(buf)
  if vim.bo[buf].modified then
    return true
  end
  local mode = vim.api.nvim_get_mode().mode
  return vim.api.nvim_get_current_buf() == buf and (mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R")
end

local function remember(buf)
  bases[buf] = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  vim.b[buf].live_mtime = disk_mtime(vim.api.nvim_buf_get_name(buf))
  pending[buf] = nil
end

local function reload(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  if busy(buf) then
    pending[buf] = true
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

-- Three-way merge of your lines and the disk's against their common base. Returns the merged
-- lines and whether it had conflicts (then the lines carry conflict markers).
local function merge3(ours, base, theirs)
  local files = {}
  for i, lines in ipairs({ ours, base, theirs }) do
    files[i] = vim.fn.tempname()
    vim.fn.writefile(lines, files[i])
  end
  local r = vim.system({ "git", "merge-file", "-p", "-L", "yours", "-L", "base", "-L", "agent",
                         files[1], files[2], files[3] }, { text = true }):wait()
  for _, f in ipairs(files) do
    os.remove(f)
  end
  if r.code < 0 or r.code > 127 then
    error("git merge-file failed: " .. (r.stderr or ""))
  end
  local lines = vim.split(r.stdout, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  return lines, r.code > 0
end

-- Replaces the buffer's lines and keeps the cursor on the same text: lines added or removed
-- above it shift it.
local function set_lines_keep_cursor(buf, new)
  local old = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local wins = vim.fn.win_findbuf(buf)
  local cursors = {}
  for _, w in ipairs(wins) do
    cursors[w] = vim.api.nvim_win_get_cursor(w)
  end
  local hunks = vim.diff(table.concat(old, "\n") .. "\n", table.concat(new, "\n") .. "\n",
                         { result_type = "indices" })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, new)
  for w, c in pairs(cursors) do
    local row = c[1]
    for _, h in ipairs(hunks) do
      local a_start, a_count, _, b_count = unpack(h)
      if a_start + math.max(a_count, 1) - 1 < c[1] then
        row = row + b_count - a_count
      end
    end
    pcall(vim.api.nvim_win_set_cursor, w, { math.max(1, math.min(row, #new)), c[2] })
  end
end

local function save(buf)
  local b = vim.b[buf]
  local path = vim.api.nvim_buf_get_name(buf)
  if not vim.bo[buf].modified then
    if pending[buf] then
      vim.schedule(function() reload(buf) end)
    end
    return
  end
  if disk_mtime(path) ~= b.live_mtime then
    local theirs = vim.fn.readfile(path)
    local ours = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local merged, conflict = merge3(ours, bases[buf] or theirs, theirs)
    set_lines_keep_cursor(buf, merged)
    -- The disk's version is the new base: what you change next is measured against it.
    bases[buf], b.live_mtime, pending[buf] = theirs, disk_mtime(path), nil
    if conflict then
      vim.notify("Live file: your edit and an agent's write touch the same lines. Resolve the "
        .. "<<<<<<< markers; the file saves when you leave insert mode.", vim.log.levels.WARN)
      return
    end
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent noautocmd write!")
  end)
  remember(buf)
end

-- Opens a file from a live file in one pane per tab: the window that the last such open used,
-- else a new split beside the live file. The pane stays the pane after you move to another file in it.
local function open_in_pane(path)
  local cur = vim.api.nvim_get_current_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win ~= cur and vim.w[win].live_pane then
      vim.api.nvim_set_current_win(win)
      vim.cmd.edit(vim.fn.fnameescape(path))
      return
    end
  end
  vim.cmd.vsplit(vim.fn.fnameescape(path))
  vim.w.live_pane = true
end

-- Opens a markdown link on the current line: the one under the cursor, else the first link to a
-- local file (a review note on the board), else the first link. Files open in the live file's pane
-- (open_in_pane); URLs in the browser.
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
    open_in_pane(vim.fn.expand(pick.target))
  end
end

-- The PR of a review note, from its file name: `[stack__]<owner>__<repo>__<number>[-<number>]__<sha>.md`.
-- A stack gives its first PR, as on the board.
function M.note_pr(path)
  local name = vim.fn.fnamemodify(path, ":t"):gsub("^stack__", "")
  local owner, repo, number = name:match("^(.-)__(.-)__(%d+)[-_]")
  return owner and ("https://github.com/%s/%s/pull/%s"):format(owner, repo, number) or nil
end

-- Opens the review agent for `url`, by default the PR on this line (the first PR link; a stack
-- shares one agent):
-- `pr-open` checks the PR out in an Orca worktree and resumes the agent that wrote its review there,
-- in a new tab, or switches to that tab if it is still open. For Erik's own PR it switches to the
-- worker whose worktree links the PR (Orca "Linked work").
function M.chat(url)
  url = url or vim.api.nvim_get_current_line():match("(https://github%.com/[^)%s]+/pull/%d+)")
  if not url then
    return vim.notify("No PR on this line")
  end
  vim.notify("Opening the review agent…")
  vim.system({ "pr-open", url }, { text = true }, vim.schedule_wrap(function(r)
    if r.code ~= 0 then
      return vim.notify(vim.trim(r.stderr ~= "" and r.stderr or r.stdout), vim.log.levels.WARN)
    end
    vim.notify(vim.trim(r.stdout))
  end))
end

function M.enable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.b[buf].live then
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  vim.b[buf].live = true
  remember(buf)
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
  vim.keymap.set("n", "<leader>va", function() M.chat() end, { buffer = buf, desc = "Open the agent for this line's PR" })
  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged" }, {
    group = group, buffer = buf, callback = function() save(buf) end,
  })
  -- A reload from disk (agent write) or a :write: remember the version the buffer now matches.
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileChangedShellPost" }, {
    group = group, buffer = buf, callback = function() remember(buf) end,
  })
  -- The disk changed: reload, unless you are typing or have an unsaved change. Then keep the
  -- buffer; your next save merges the agent's write in.
  vim.api.nvim_create_autocmd("FileChangedShell", {
    group = group, buffer = buf,
    callback = function()
      if busy(buf) then
        pending[buf] = true
        vim.v.fcs_choice = ""
      else
        vim.v.fcs_choice = "reload"
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group, buffer = buf,
    callback = function()
      if watchers[buf] then
        watchers[buf]:stop()
        watchers[buf] = nil
      end
      bases[buf], pending[buf] = nil, nil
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

-- Review notes (the PR watcher's findings) open their PR's review agent too.
vim.api.nvim_create_autocmd("BufReadPost", {
  group = vim.api.nvim_create_augroup("review_notes", {}),
  pattern = "*/pr-review/reviews/*.md",
  callback = function(ev)
    local url = M.note_pr(ev.file)
    if url then
      vim.keymap.set("n", "<leader>va", function() M.chat(url) end,
        { buffer = ev.buf, desc = "Open the review agent for this note's PR" })
    end
  end,
})

vim.api.nvim_create_user_command("Live", function() M.enable() end,
  { desc = "Reload this file when it changes on disk and save each edit at once" })

vim.keymap.set("n", "<leader>vb", function()
  vim.cmd("edit " .. vim.fn.fnameescape(M.patterns[1]))
end, { desc = "PM board" })

return M
