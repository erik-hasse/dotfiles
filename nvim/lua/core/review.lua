-- Review in place. Everything lives in the topic's review.md (bin/workdir): a list of threads, each
-- anchored to lines of the worktree. Claude starts some threads as tour stops; Erik starts the rest
-- with comments on lines. ]r / [r walk all threads in file order, with the current one in a split.
--
--   # Review: <title>
--   Root: /abs/worktree
--   Base: <ref the change is measured against>      (optional)
--   Agent: <Orca terminal handle of the author>      (optional)
--
--   ## [ ] path/from/root.py:12-40 · Frozen dataclass or Pydantic here?
--   → Claude's note: a stop is a thread whose first entry is Claude's.
--
--   ## [ ] path/from/root.py:14
--   > quoted line
--
--   Erik's comment: a thread whose first entry is Erik's.
--
--   → Claude's reply
--
--   Erik: a follow-up
--
-- Claude's entries start "→ ", Erik's later ones "Erik: "; a ticked box is resolved. Erik's new
-- comment goes after the last stop above it in the same file, so file order is reading order.
-- An old tour.json is imported into review.md as stops the first time its tour starts.
local M = {}

local ns = vim.api.nvim_create_namespace("review")
local walk_ns = vim.api.nvim_create_namespace("review_walk")
local walk -- the running walk through the threads, if any (Walking the threads, below)
local redraw_walk -- re-renders the walk's split after a write (set with the walk)
local WORK = vim.fs.normalize(vim.env.WORK_HOME or "~/work")

local function in_work(path)
  return path == WORK or vim.startswith(path, WORK .. "/")
end

local function buf_path(buf)
  local name = vim.api.nvim_buf_get_name(buf or 0)
  return name ~= "" and vim.fs.normalize(vim.fn.fnamemodify(name, ":p")) or nil
end

-- The folder that relative paths in review.md start from, when it has no Root: line.
local function root_of(path)
  if in_work(path) then
    return vim.fs.dirname(path)
  end
  return vim.fs.root(path, ".git") or vim.fs.dirname(path)
end

-- `quiet` is for background lookups (the marks on BufEnter): a failure there is not an error.
local function topic_dir(path, peek, quiet)
  local cmd = peek and { "workdir", "-n", vim.fs.dirname(path) } or { "workdir", vim.fs.dirname(path) }
  local res = vim.system(cmd, { text = true }):wait()
  if res.code ~= 0 then
    if not quiet then
      vim.notify("workdir: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
    end
    return nil
  end
  return vim.trim(res.stdout)
end

local function relpath(root, path)
  return vim.fs.relpath(root, path) or path
end

-- Comments --------------------------------------------------------------------------------------

local function range_label(l1, l2)
  return ("%d%s"):format(l1, l2 > l1 and ("-" .. l2) or "")
end

-- Each block: "## [ ] path:l1[-l2]" with an optional " · title", quoted lines ("> "), then a thread
-- of entries: Claude's ("→ "), Erik's first text (no prefix) and his follow-ups ("Erik: "). An entry
-- runs until the next. A stop is a block whose first entry is Claude's.
-- State: resolved when ticked; a stop with only its note is "stop"; answered when the last entry is
-- Claude's; else open. Returns the blocks and the header fields (root, base, agent, title).
local function parse(file)
  local items, meta = {}, {}
  if vim.fn.filereadable(file) == 0 then
    return items, meta
  end
  local cur
  for i, line in ipairs(vim.fn.readfile(file)) do
    local mark, rel, l1, l2, rest = line:match("^## %[([ xX])%] (.-):(%d+)%-?(%d*)(.*)$")
    if mark then
      local title = rest:match("^%s*·%s*(.-)%s*$")
      cur = { done = mark ~= " ", file = rel, line = tonumber(l1), ["end"] = tonumber(l2) or tonumber(l1),
              title = title ~= "" and title or nil, quote = {}, entries = {}, lnum = i, last = i }
      table.insert(items, cur)
    elseif cur then
      cur.last = i
      local entry = cur.entries[#cur.entries]
      if line:match("^→") then
        table.insert(cur.entries, { who = "claude", lines = { (line:gsub("^→%s*", "")) } })
      elseif line:match("^Erik:") then
        table.insert(cur.entries, { who = "erik", lines = { (line:gsub("^Erik:%s*", "")) } })
      elseif line:match("^>") and not entry then
        table.insert(cur.quote, line)
      elseif entry then
        table.insert(entry.lines, line)
      elseif line ~= "" then
        table.insert(cur.entries, { who = "erik", lines = { line } })
      end
    else
      meta.root = meta.root or line:match("^Root:%s*(.-)%s*$")
      meta.base = meta.base or line:match("^Base:%s*(.-)%s*$")
      meta.agent = meta.agent or line:match("^Agent:%s*(.-)%s*$")
      meta.title = meta.title or line:match("^# Review:%s*(.-)%s*$")
    end
  end
  for idx, c in ipairs(items) do
    c.idx = idx
    for _, e in ipairs(c.entries) do
      while #e.lines > 0 and e.lines[#e.lines] == "" do
        table.remove(e.lines)
      end
    end
    local first, last = c.entries[1], c.entries[#c.entries]
    c.stop = first ~= nil and first.who == "claude"
    c.text = first and first.who == "erik" and first.lines or {}
    if c.done then
      c.state = "resolved"
    elseif c.stop and #c.entries == 1 then
      c.state = "stop"
    else
      c.state = (last and last.who == "claude") and "answered" or "open"
    end
  end
  return items, meta
end

-- Identifies a block across rewrites of the file.
local function key_of(c)
  local first = c.entries[1]
  return table.concat({ c.file, c.line, c["end"], c.title or "", first and first.who or "",
                        first and (first.lines[1] or "") or "" }, "\31")
end

local function block_lines(c)
  local out = { ("## [%s] %s:%s%s"):format(c.done and "x" or " ", c.file, range_label(c.line, c["end"]),
                                       c.title and (" · " .. c.title) or "") }
  vim.list_extend(out, c.quote)
  if #c.quote > 0 or not c.stop then
    table.insert(out, "")
  end
  for k, e in ipairs(c.entries) do
    local prefix = e.who == "claude" and "→ " or (k == 1 and "" or "Erik: ")
    table.insert(out, prefix .. (e.lines[1] or ""))
    vim.list_extend(out, vim.list_slice(e.lines, 2))
    table.insert(out, "")
  end
  return out
end

-- Reads the block for `c` afresh, lets `change` modify it, and writes it back in place.
local function update_comment(file, c, change)
  local fresh
  local want = key_of(c)
  for _, b in ipairs(parse(file)) do
    if not fresh and key_of(b) == want then
      fresh = b
    end
  end
  if not fresh then
    vim.notify("That comment is no longer in review.md", vim.log.levels.ERROR)
    return
  end
  change(fresh)
  local lines = vim.fn.readfile(file)
  local out = vim.list_slice(lines, 1, fresh.lnum - 1)
  vim.list_extend(out, block_lines(fresh))
  vim.list_extend(out, vim.list_slice(lines, fresh.last + 1))
  vim.fn.writefile(out, file)
  return fresh
end

-- The thread as markdown, for the comment box and the list's preview.
local function thread_text(c, with_quote)
  local out = {}
  if with_quote then
    vim.list_extend(out, c.quote)
    table.insert(out, "")
  end
  for _, e in ipairs(c.entries) do
    table.insert(out, e.who == "claude" and "**Claude**" or "**Erik**")
    vim.list_extend(out, e.lines)
    table.insert(out, "")
  end
  while #out > 0 and out[#out] == "" do
    table.remove(out)
  end
  return out
end

local function review_file(buf)
  local path = buf_path(buf)
  if not path then
    return nil
  end
  local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
  return dir and (dir .. "/review.md"), path
end

local STYLE = {
  open = { sign = "▍", hl = "DiagnosticInfo", virt = "DiagnosticVirtualTextInfo" },
  answered = { sign = "↩", hl = "DiagnosticHint", virt = "DiagnosticVirtualTextHint" },
  resolved = { sign = "✓", hl = "Comment", virt = "Comment" },
  stop = { sign = "◆", hl = "Special", virt = "Comment" },
}

local function wrap(lines, width)
  local out = {}
  for _, para in ipairs(lines) do
    local cur = ""
    for word in para:gmatch("%S+") do
      if cur ~= "" and vim.fn.strdisplaywidth(cur .. " " .. word) > width then
        table.insert(out, cur)
        cur = word
      else
        cur = cur == "" and word or (cur .. " " .. word)
      end
    end
    table.insert(out, cur)
  end
  return out
end

-- The whole thread as virtual lines under the comment's last line (Space v i).
local function inline_lines(buf, c)
  local code = vim.api.nvim_buf_get_lines(buf, c["end"] - 1, c["end"], false)[1] or ""
  local pad = string.rep(" ", #(code:match("^%s*")))
  local width = math.max(30, math.min(96, vim.o.columns - #pad - 20))
  local st = STYLE[c.state]
  local out = {}
  for _, e in ipairs(c.entries) do
    local label = e.who == "claude" and "Claude " or "Erik   "
    local hl = e.who == "claude" and st.virt or "Normal"
    for k, l in ipairs(wrap(e.lines, width)) do
      table.insert(out, {
        { pad .. "│ ", st.hl },
        { k == 1 and label or "       ", e.who == "claude" and "DiagnosticHint" or "Title" },
        { l, hl },
      })
    end
  end
  return out
end

-- review.md folders watched for writes, so Claude's replies show without leaving the buffer.
local watched = {}

local function watch(dir)
  if watched[dir] then
    return
  end
  local handle = vim.uv.new_fs_event()
  if not handle then
    return
  end
  watched[dir] = handle
  handle:start(dir, {}, vim.schedule_wrap(function(_, fname)
    if fname ~= "review.md" then
      return
    end
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.b[b].review_dir == dir then
        M.refresh(b)
      end
    end
    if walk and vim.fs.dirname(walk.file) == dir and redraw_walk then
      redraw_walk()
    end
  end))
end

function M.refresh(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= "" then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local path = buf_path(buf)
  if not path or vim.fs.basename(path) == "review.md" then
    return
  end
  local dir = in_work(path) and vim.fs.dirname(path) or vim.b[buf].review_dir
  if not dir then
    -- Only look up the topic folder when the buffer sits in a git repo; cache it per buffer.
    if not vim.fs.root(path, ".git") or path:find("/.git/", 1, true) then
      return
    end
    dir = topic_dir(path, true, true)
    if not dir then
      return -- no topic folder yet, so no comments
    end
  end
  vim.b[buf].review_dir = dir
  watch(dir)
  local items, meta = parse(dir .. "/review.md")
  local rel = relpath(meta.root or root_of(path), path)
  local count = vim.api.nvim_buf_line_count(buf)
  for _, c in ipairs(items) do
    if c.file == rel and c["end"] <= count then
      local st = STYLE[c.state]
      local virt
      if not vim.g.review_inline and c.state ~= "resolved" then
        local last = c.entries[#c.entries]
        local first = c.state == "stop" and (c.title or "") or ((last and last.lines[1]) or "")
        virt = { { "  " .. (c.state == "answered" and "→ " or "") .. first, st.virt } }
      end
      vim.api.nvim_buf_set_extmark(buf, ns, c.line - 1, 0, {
        sign_text = st.sign, sign_hl_group = st.hl, virt_text = virt,
      })
      if vim.g.review_inline and #c.entries > 0 then
        vim.api.nvim_buf_set_extmark(buf, ns, c["end"] - 1, 0, { virt_lines = inline_lines(buf, c) })
      end
    end
  end
end

local function refresh_all()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      M.refresh(b)
    end
  end
end

function M.toggle_inline()
  vim.g.review_inline = not vim.g.review_inline
  refresh_all()
end

-- Adds Erik's comment on l1-l2 of `path`. It goes after the last stop above it in the same file
-- (before the next stop), so reading review.md in order follows the tour; otherwise at the end.
local function write_comment(file, path, l1, l2, body)
  local items, meta = parse(file)
  local root = meta.root or root_of(path)
  local rel = relpath(root, path)
  local lines = vim.fn.filereadable(file) == 1 and vim.fn.readfile(file) or { "# Review", "", "Root: " .. root, "" }
  local code = vim.api.nvim_buf_get_lines(0, l1 - 1, l2, false)
  local block = { ("## [ ] %s:%s"):format(rel, range_label(l1, l2)) }
  for i = 1, math.min(#code, 6) do
    table.insert(block, "> " .. code[i])
  end
  if #code > 6 then
    table.insert(block, "> …")
  end
  table.insert(block, "")
  vim.list_extend(block, body)
  table.insert(block, "")

  local after
  for k, c in ipairs(items) do
    if c.stop and c.file == rel and c.line <= l1 then
      after = k
    end
  end
  local at -- the line the block goes before; nil appends
  if after then
    for k = after + 1, #items do
      if items[k].stop then
        at = items[k].lnum
        break
      end
    end
  end
  if at then
    local out = vim.list_slice(lines, 1, at - 1)
    vim.list_extend(out, block)
    vim.list_extend(out, vim.list_slice(lines, at))
    lines = out
  else
    if #lines > 0 and lines[#lines] ~= "" then
      table.insert(lines, "")
    end
    vim.list_extend(lines, block)
  end
  vim.fn.writefile(lines, file)
end

-- A small editor box: <C-s> or <CR> in normal mode saves, q or <Esc> cancels. `reply` shows in a
-- read-only box under it, wrapped; both close together. `keys` maps more keys to fn(body).
local function edit_box(opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, opts.lines or {})
  local reply = opts.reply or {}
  local width = math.min(80, vim.o.columns - 4)
  local col = math.max(0, math.min(vim.fn.screencol() - 1, vim.o.columns - width - 2))
  local function float(b, enter, cfg)
    cfg = vim.tbl_extend("force", {
      relative = "editor", row = 0, col = col, width = width, height = 1, border = "rounded",
      style = "minimal",
    }, cfg)
    cfg.title_pos = cfg.title and "left" or nil
    cfg.footer_pos = cfg.footer and "right" or nil
    local w = vim.api.nvim_open_win(b, enter, cfg)
    vim.wo[w].wrap = true
    vim.wo[w].linebreak = true
    return w
  end
  local win = float(buf, true, {
    title = opts.title, footer = opts.footer or " <C-s> save · q cancel ",
  })
  local rwin
  if #reply > 0 then
    local rbuf = vim.api.nvim_create_buf(false, true)
    vim.bo[rbuf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(rbuf, 0, -1, false, reply)
    vim.bo[rbuf].modifiable = false
    rwin = float(rbuf, false, { title = opts.reply_title or " Thread ", focusable = true })
  end

  -- Size both to their wrapped text, then place them below the cursor line, or above it if they
  -- don't fit there.
  local avail = vim.o.lines - vim.o.cmdheight - 2
  local eh = math.max(3, vim.api.nvim_win_text_height(win, {}).all)
  local rh = rwin and vim.api.nvim_win_text_height(rwin, {}).all or 0
  local function total() return eh + 2 + (rwin and rh + 2 or 0) end
  while total() > avail and (rh > 3 or eh > 3) do
    if rh > 3 then rh = rh - 1 else eh = eh - 1 end
  end
  local cur = vim.fn.screenrow()
  local top = (cur + total() <= avail) and cur or math.max(0, cur - 1 - total())
  -- The thread sits above the box, so the box is next to what it answers.
  local rtop, etop = top, top
  if rwin then
    etop = top + rh + 2
    vim.api.nvim_win_set_config(rwin, { relative = "editor", row = rtop, col = col, height = rh })
    vim.api.nvim_win_call(rwin, function() vim.cmd("normal! G") end)
  end
  vim.api.nvim_win_set_config(win, { relative = "editor", row = etop, col = col, height = eh })

  local function close()
    for _, w in ipairs({ win, rwin }) do
      if w and vim.api.nvim_win_is_valid(w) then
        vim.api.nvim_win_close(w, true)
      end
    end
    vim.cmd.stopinsert()
  end
  vim.api.nvim_create_autocmd("WinClosed", { pattern = tostring(win), once = true, callback = close })
  local function body()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    return vim.trim(table.concat(lines, "\n")) ~= "" and lines or nil
  end
  local function save()
    local b = body()
    close()
    if b then
      opts.on_save(b)
    end
  end
  vim.keymap.set({ "n", "i" }, "<C-s>", save, { buffer = buf })
  vim.keymap.set("n", "<CR>", save, { buffer = buf })
  vim.keymap.set("n", "q", close, { buffer = buf })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf })
  for lhs, fn in pairs(opts.keys or {}) do
    vim.keymap.set({ "n", "i" }, lhs, function()
      local b = body()
      close()
      fn(b)
    end, { buffer = buf })
  end
  if rwin then
    local rbuf = vim.api.nvim_win_get_buf(rwin)
    vim.keymap.set("n", "q", function() vim.api.nvim_set_current_win(win) end, { buffer = rbuf })
  end
  if opts.insert then
    vim.cmd.startinsert()
  end
end

function M.comment(l1, l2)
  local file, path = review_file(0)
  if not file then
    return
  end
  local src = vim.api.nvim_get_current_buf()
  edit_box({
    title = " comment on " .. range_label(l1, l2) .. " ", insert = true,
    on_save = function(body)
      vim.api.nvim_buf_call(src, function()
        write_comment(file, path, l1, l2, body)
      end)
      M.refresh(src)
      if redraw_walk then
        redraw_walk()
      end
    end,
  })
end

-- The thread under the cursor: the walk's current thread when the cursor is in it (or in the walk's
-- split), else the narrowest thread covering the line, Erik's own before a stop.
local function comment_here(file, path)
  local items, meta = parse(file)
  if walk and walk.file == file and walk.key then
    local cur
    for _, c in ipairs(items) do
      cur = cur or (key_of(c) == walk.key and c) or nil
    end
    local l = vim.fn.line(".")
    if cur and (vim.api.nvim_get_current_win() == walk.win
        or (buf_path(0) == path and cur.line <= l and l <= cur["end"])) then
      return cur
    end
  end
  if vim.bo.buftype ~= "" then
    return nil
  end
  local rel = relpath(meta.root or root_of(path), path)
  local l = vim.fn.line(".")
  local found
  for _, c in ipairs(items) do
    if c.file == rel and c.line <= l and l <= c["end"] then
      local better = not found
          or (c["end"] - c.line) < (found["end"] - found.line)
          or ((c["end"] - c.line) == (found["end"] - found.line) and found.stop and not c.stop)
      found = better and c or found
    end
  end
  return found
end

-- Claude sessions to send to. The default is the review's author ("Agent:" in review.md, an Orca
-- terminal handle), then the only Claude session in this worktree. `pick` (or no default) asks,
-- listing those first. Calls `cb(terminal)`.
local function pick_agent(file, path, pick, cb)
  local res = vim.system({ "orca", "terminal", "list", "--json" }, { text = true }):wait()
  local ok, data = pcall(vim.json.decode, res.stdout or "")
  if not ok then
    vim.notify("orca terminal list failed", vim.log.levels.ERROR)
    return
  end
  local _, meta = parse(file)
  local author = meta.agent or (walk and walk.agent) or nil
  local root = meta.root or root_of(path)
  local agents, default, here = {}, nil, {}
  for _, t in ipairs(data.result.terminals) do
    if t.agentIdentity == "claude" and t.connected then
      if t.handle == author then
        default = t
      elseif t.worktreePath == root then
        table.insert(here, t)
      end
      table.insert(agents, t)
    end
  end
  default = default or (#here == 1 and here[1]) or nil
  if default and not pick then
    return cb(default)
  end
  local function rank(t)
    return t == default and 0 or (t.worktreePath == root and 1 or 2)
  end
  table.sort(agents, function(a, b) return rank(a) < rank(b) end)
  vim.ui.select(agents, {
    prompt = "Send to which Claude?",
    format_item = function(t)
      -- A Claude with its prompt open in an editor takes the editor's title; name it plainly.
      local title = (t.title or ""):find("claude%-prompt%-") and "Claude (prompt editor open)" or t.title
      return ("%s%s  (%s)"):format(t == default and "★ " or "", vim.fs.basename(t.worktreePath), title)
    end,
  }, function(t)
    if t then
      cb(t)
    end
  end)
end

-- claude-send posts to the session's inbox socket, falling back to typing into its terminal.
local function deliver(t, message, after)
  vim.system({ "claude-send", t.handle, message }, { text = true },
    vim.schedule_wrap(function(r)
      if r.code ~= 0 then
        return vim.notify("Send failed: " .. (r.stderr or ""), vim.log.levels.ERROR)
      end
      vim.notify(("Sent to %s (%s)%s"):format(t.title, vim.trim(r.stdout or ""), after or ""))
    end))
end

local function label_of(c)
  return ("%s:%s%s"):format(c.file, range_label(c.line, c["end"]), c.title and (" · " .. c.title) or "")
end

-- Hands one thread to Claude's chat to talk through; the thread gets the outcome afterwards.
local function discuss(file, path, c)
  local lines = {
    ("Erik wants to talk through the review thread %s (in %s)."):format(label_of(c), file),
    "Explain it here in chat and discuss until he's satisfied. Then add a short `→` outcome to the end",
    "of that block in review.md, without ticking it.",
    "",
  }
  vim.list_extend(lines, thread_text(c, true))
  pick_agent(file, path, false, function(t)
    deliver(t, table.concat(lines, "\n"), ": switch to its tab to talk")
  end)
end

local function after_write(src)
  if src and vim.api.nvim_buf_is_valid(src) then
    M.refresh(src)
  end
  if redraw_walk then
    redraw_walk()
  end
end

-- The thread here (see comment_here). Erik's own comment with no reply yet: the box edits his text.
-- Otherwise it shows the thread and the box adds a follow-up. <C-d> takes it to Claude's chat, <C-x>
-- resolves it.
function M.view()
  local file, path = review_file(0)
  if walk and vim.api.nvim_get_current_win() == walk.win then
    file, path = walk.file, walk.path
  end
  if not file then
    return
  end
  local found = comment_here(file, path)
  if not found then
    vim.notify("No comment on this line")
    return
  end
  local src = vim.api.nvim_get_current_buf()
  local fresh = not found.stop and #found.entries <= 1
  local in_split = walk ~= nil and walk.key == key_of(found) and walk.win ~= nil
      and vim.api.nvim_win_is_valid(walk.win)
  local function add(c, body)
    if fresh then
      c.entries = { { who = "erik", lines = body } }
    else
      table.insert(c.entries, { who = "erik", lines = body })
    end
    c.done = false
  end
  edit_box({
    title = (" %s %s · %s "):format(STYLE[found.state].sign, found.stop and "stop" or found.state,
                                     found.title or range_label(found.line, found["end"])),
    footer = (" <C-s> %s · <C-d> discuss in chat · <C-x> %s · q close "):format(
      fresh and "save" or "reply", found.done and "reopen" or "resolve"),
    lines = fresh and found.text or {},
    -- The walk's split already shows its current thread; repeat it only when it isn't on screen.
    reply = not fresh and not in_split and thread_text(found) or nil,
    insert = not fresh,
    on_save = function(body)
      update_comment(file, found, function(c) add(c, body) end)
      after_write(src)
    end,
    keys = {
      ["<C-d>"] = function(body)
        -- What Erik typed joins the thread first (a follow-up, or his edited text), so chat sees it.
        if body and not (fresh and vim.deep_equal(body, found.text)) then
          found = update_comment(file, found, function(c) add(c, body) end) or found
          found = select(1, parse(file))[found.idx] or found
          after_write(src)
        end
        discuss(file, path, found)
      end,
      ["<C-x>"] = function()
        update_comment(file, found, function(c) c.done = not c.done end)
        after_write(src)
      end,
    },
  })
end

function M.resolve()
  local file, path = review_file(0)
  if walk and vim.api.nvim_get_current_win() == walk.win then
    file, path = walk.file, walk.path
  end
  local found = file and comment_here(file, path)
  if not found then
    vim.notify("No comment on this line")
    return
  end
  update_comment(file, found, function(c) c.done = not c.done end)
  after_write(vim.api.nvim_get_current_buf())
end

function M.open_review()
  local file = review_file(0)
  if file then
    vim.cmd("split " .. vim.fn.fnameescape(file))
  end
end

-- Every thread, answered first, then open, then stops, then resolved; the preview shows it whole.
function M.list()
  local file, path = review_file(0)
  if not file then
    return
  end
  local comments, meta = parse(file)
  local root = meta.root or root_of(path)
  local order = { answered = 1, open = 2, stop = 3, resolved = 4 }
  table.sort(comments, function(a, b)
    if order[a.state] ~= order[b.state] then
      return order[a.state] < order[b.state]
    end
    return a.idx < b.idx
  end)
  local items = {}
  for _, c in ipairs(comments) do
    local last = c.entries[#c.entries]
    local summary = c.state == "stop" and (c.title or "")
        or ((c.state == "answered" and "→ " or "") .. ((last and last.lines[1]) or ""))
    local label = ("%s:%s"):format(c.file, range_label(c.line, c["end"]))
    local preview = { ("## %s %s · %s"):format(STYLE[c.state].sign, c.state, label_of(c)), "" }
    vim.list_extend(preview, thread_text(c, true))
    table.insert(items, {
      text = label .. " " .. summary, file = root .. "/" .. c.file, pos = { c.line, 0 },
      state = c.state, label = label, summary = summary, key = key_of(c),
      preview = { text = table.concat(preview, "\n"), ft = "markdown", loc = false },
    })
  end
  if #items == 0 then
    vim.notify("No review threads")
    return
  end
  Snacks.picker({
    title = "Review threads",
    items = items,
    preview = "preview",
    sort = { fields = { "score:desc", "idx" } },
    format = function(item)
      local st = STYLE[item.state]
      return { { st.sign .. " ", st.hl }, { item.label, "SnacksPickerFile" }, { "  " }, { item.summary, st.hl } }
    end,
    -- Jump to the thread and open its box straight away; during a walk, make it the walk's current one.
    confirm = function(picker, item)
      picker:close()
      if not item then
        return
      end
      -- The picker gives focus back to the old window on a scheduled callback; go after it.
      vim.schedule(function()
        vim.schedule(function()
          if walk and walk.file == file then
            walk.key = item.key
            M.walk_show()
            M.view()
            return
          end
          vim.cmd("edit " .. vim.fn.fnameescape(item.file))
          vim.api.nvim_win_set_cursor(0, { item.pos[1], 0 })
          vim.cmd("normal! zz")
          M.view()
        end)
      end)
    end,
  })
end

function M.send(pick)
  local file, path = review_file(0)
  if walk then
    file, path = walk.file, walk.path
  end
  if not file or vim.fn.filereadable(file) == 0 then
    vim.notify("No review comments yet", vim.log.levels.WARN)
    return
  end
  local message = ("Review comments are ready in %s: work through the open ones."):format(file)
  pick_agent(file, path, pick, function(t) deliver(t, message) end)
end

-- Walking the threads -----------------------------------------------------------------------------

-- walk: { file, path, root, base, agent, title, key, win, buf, code_win, saved_wrap }
-- The current thread shows in its own split on the right, not a float, so it never covers the code
-- it talks about. Long code lines wrap in the code window while the walk runs.

-- An old tour.json becomes stops at the top of review.md, once.
local function import_tour(file, tour_file)
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(tour_file), "\n"))
  if not ok or type(data) ~= "table" or type(data.stops) ~= "table" then
    return
  end
  local items = parse(file)
  for _, c in ipairs(items) do
    if c.stop then
      return -- already has stops
    end
  end
  local lines = vim.fn.filereadable(file) == 1 and vim.fn.readfile(file) or {}
  local first = items[1] and items[1].lnum or (#lines + 1)
  local head = vim.list_slice(lines, 1, first - 1)
  while #head > 0 and head[#head] == "" do
    table.remove(head)
  end
  local has = {}
  for k, l in ipairs(head) do
    if l:match("^# Review%s*$") and data.title then
      head[k] = "# Review: " .. data.title
    end
    has[l:match("^(%a+):") or l:match("^# Review") or ""] = true
  end
  local out = {}
  if not has["# Review"] then
    table.insert(out, "# Review: " .. (data.title or "tour"))
    table.insert(out, "")
  end
  vim.list_extend(out, head)
  if not has.Root and data.root then table.insert(out, "Root: " .. data.root) end
  if not has.Base and data.base then table.insert(out, "Base: " .. data.base) end
  if not has.Agent and data.agent then table.insert(out, "Agent: " .. data.agent) end
  if out[#out] ~= "" then table.insert(out, "") end
  for _, st in ipairs(data.stops) do
    table.insert(out, ("## [ ] %s:%s · %s"):format(st.file, range_label(st.line or 1, st["end"] or st.line or 1),
                                                    st.title or st.file))
    local note = vim.split(st.note or "", "\n")
    note[1] = "→ " .. (note[1] or "")
    vim.list_extend(out, note)
    table.insert(out, "")
  end
  vim.list_extend(out, vim.list_slice(lines, first))
  vim.fn.writefile(out, file)
end

local function walk_items()
  local items, meta = parse(walk.file)
  local idx = 1
  for k, c in ipairs(items) do
    if key_of(c) == walk.key then
      idx = k
    end
  end
  return items, meta, idx
end

-- Renders the current thread into the split; with `move`, also opens its code.
local function render(move)
  local items, meta, idx = walk_items()
  local c = items[idx]
  if not c then
    return
  end
  walk.key = key_of(c)
  walk.root = meta.root or walk.root
  walk.agent = meta.agent or walk.agent
  if move then
    local file = c.file:sub(1, 1) == "/" and c.file or (walk.root .. "/" .. c.file)
    if walk.code_win and vim.api.nvim_win_is_valid(walk.code_win) then
      vim.api.nvim_set_current_win(walk.code_win)
    end
    walk.code_win = vim.api.nvim_get_current_win()
    vim.cmd("edit " .. vim.fn.fnameescape(file))
    local cw = vim.wo[walk.code_win]
    walk.saved_wrap = walk.saved_wrap or { wrap = cw.wrap, linebreak = cw.linebreak, breakindent = cw.breakindent }
    cw.wrap, cw.linebreak, cw.breakindent = true, true, true
    local last = vim.api.nvim_buf_line_count(0)
    local l1 = math.min(c.line, last)
    local l2 = math.min(c["end"], last)
    vim.api.nvim_win_set_cursor(0, { l1, 0 })
    vim.cmd("normal! zvzt")
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      vim.api.nvim_buf_clear_namespace(b, walk_ns, 0, -1)
    end
    vim.api.nvim_buf_set_extmark(0, walk_ns, l1 - 1, 0, { end_row = l2, hl_group = "CursorLine", hl_eol = true })
  end

  local st = STYLE[c.state]
  local kind = c.stop and ("stop" .. (c.state ~= "stop" and (" · " .. c.state) or "")) or c.state
  local text = { ("**%d/%d  %s %s**"):format(idx, #items, st.sign, c.title or kind), "" }
  table.insert(text, ("`%s:%s`%s"):format(c.file, range_label(c.line, c["end"]), c.title and ("  _" .. kind .. "_") or ""))
  table.insert(text, "")
  vim.list_extend(text, thread_text(c, not c.stop))
  vim.list_extend(text, { "", "_]r [r move · r reply · x resolve · q end · Space v: c comment, s send, l list_" })
  if not (walk.buf and vim.api.nvim_buf_is_valid(walk.buf)) then
    walk.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[walk.buf].filetype = "markdown"
    local function km(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = walk.buf, desc = desc }) end
    km("q", function() M.tour_end() end, "End the walk")
    km("r", M.view, "Reply to this thread")
    km("<CR>", M.view, "Reply to this thread")
    km("x", M.resolve, "Resolve or reopen this thread")
  end
  vim.bo[walk.buf].modifiable = true
  vim.api.nvim_buf_set_lines(walk.buf, 0, -1, false, text)
  vim.bo[walk.buf].modifiable = false
  local width = math.max(44, math.min(72, math.floor(vim.o.columns * 0.33)))
  if not (walk.win and vim.api.nvim_win_is_valid(walk.win)) then
    walk.win = vim.api.nvim_open_win(walk.buf, false, { split = "right", win = -1, width = width })
    local w = vim.wo[walk.win]
    w.wrap, w.linebreak, w.number, w.relativenumber = true, true, false, false
    w.signcolumn, w.foldcolumn, w.winfixwidth, w.cursorline = "no", "0", true, false
    w.winbar = " " .. (meta.title or walk.title or "review"):gsub("%%", "%%%%")
    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(walk.win), once = true,
      callback = function() vim.schedule(function() M.tour_end() end) end,
    })
  end
  vim.api.nvim_win_set_width(walk.win, width)
  if move then
    vim.api.nvim_win_call(walk.win, function() vim.cmd("normal! gg") end)
  end
end

redraw_walk = function()
  if walk then
    render(false)
  end
end

function M.walk_show()
  if walk then
    render(true)
  end
end

-- Starts walking the threads of this buffer's topic, or of `file` (a review.md, a topic folder, or an
-- old tour.json, as `ov --tour` passes). A walk already on that file resumes where it was.
function M.tour_start(file)
  local path = buf_path(0) or (vim.fn.getcwd() .. "/.")
  local dir
  if file then
    file = vim.fs.normalize(file)
    dir = vim.fn.isdirectory(file) == 1 and file or vim.fs.dirname(file)
  else
    dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
  end
  if not dir then
    return
  end
  local review = dir .. "/review.md"
  if vim.fn.filereadable(dir .. "/tour.json") == 1 then
    import_tour(review, dir .. "/tour.json")
  end
  local items, meta = parse(review)
  if #items == 0 then
    vim.notify("No review threads for this topic: ask Claude for a tour", vim.log.levels.WARN)
    return
  end
  if walk and walk.file == review then
    return render(true)
  end
  M.tour_end()
  local code_path = in_work(path) and ((meta.root or "") .. "/" .. items[1].file) or path
  walk = { file = review, path = code_path, root = meta.root or root_of(path), base = meta.base,
           agent = meta.agent, title = meta.title, key = key_of(items[1]) }
  if walk.base then
    -- Signs show what changed against the base, not against the index.
    pcall(require("gitsigns").change_base, walk.base, true)
  end
  render(true)
end

function M.tour_move(step)
  if not walk then
    return M.tour_start()
  end
  local items, _, idx = walk_items()
  if step > 0 and idx >= #items then
    return M.tour_finish()
  end
  local nxt = items[math.max(1, math.min(#items, idx + step))]
  walk.key = key_of(nxt)
  render(true)
  return true
end

-- ]r past the last thread: offer to send the open comments and end the walk.
function M.tour_finish()
  local open = 0
  for _, c in ipairs(parse(walk.file)) do
    open = open + (c.state == "open" and 1 or 0)
  end
  local question = open > 0
      and ("Send %d open thread%s to Claude and end the walk?"):format(open, open == 1 and "" or "s")
      or "No open threads. End the walk?"
  if vim.fn.confirm(question, "&Yes\n&No", 2) ~= 1 then
    return true
  end
  local file, path = walk.file, walk.path
  M.tour_end()
  if open > 0 then
    pick_agent(file, path, false, function(t)
      deliver(t, ("Review comments are ready in %s: work through the open ones."):format(file))
    end)
  end
  return true
end

function M.tour_end()
  if not walk then
    return
  end
  local w = walk
  walk = nil
  if w.win and vim.api.nvim_win_is_valid(w.win) then
    vim.api.nvim_win_close(w.win, true)
  end
  if w.saved_wrap and w.code_win and vim.api.nvim_win_is_valid(w.code_win) then
    for k, v in pairs(w.saved_wrap) do
      vim.wo[w.code_win][k] = v
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    vim.api.nvim_buf_clear_namespace(b, walk_ns, 0, -1)
  end
  if w.base then
    pcall(require("gitsigns").reset_base, true)
  end
end

-- Picks a file in this buffer's topic folder: plans, reports and drafts that agents wrote.
function M.topic_files()
  local path = buf_path(0) or (vim.fn.getcwd() .. "/.")
  local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path, true)
  if dir and vim.fn.isdirectory(dir) == 0 then
    vim.notify("No topic folder yet: " .. dir)
  elseif dir then
    Snacks.picker.files({ cwd = dir, title = "Topic: " .. vim.fs.basename(dir) })
  end
end

-- The diff of this file against the review's base (or origin/main), side by side.
function M.diff()
  require("gitsigns").diffthis(walk and walk.base or "origin/main", { vertical = true })
end

-- Called by `ov --tour` over the worktree's socket: leaves any float, then starts the walk.
function _G.OrcaTour(file)
  if vim.api.nvim_win_get_config(0).relative ~= "" then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(w).relative == "" then
        vim.api.nvim_set_current_win(w)
        break
      end
    end
  end
  M.tour_start(file)
  return ""
end

-- Keys ------------------------------------------------------------------------------------------

local map = vim.keymap.set
map("n", "<leader>vc", function()
  local l = vim.fn.line(".")
  M.comment(l, l)
end, { desc = "Comment on line" })
map("x", "<leader>vc", function()
  local a, b = vim.fn.line("v"), vim.fn.line(".")
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  M.comment(math.min(a, b), math.max(a, b))
end, { desc = "Comment on selection" })
map("n", "<leader>vv", M.view, { desc = "Thread here: reply, discuss, resolve" })
map("n", "<leader>vx", M.resolve, { desc = "Resolve or reopen the thread here" })
map("n", "<leader>vi", M.toggle_inline, { desc = "Show threads inline" })
map("n", "<leader>vf", M.topic_files, { desc = "Files in the topic folder" })
map("n", "<leader>vr", M.open_review, { desc = "Open review.md" })
map("n", "<leader>vl", M.list, { desc = "List all threads" })
map("n", "<leader>vs", function() M.send() end, { desc = "Send open threads to Claude" })
map("n", "<leader>vS", function() M.send(true) end, { desc = "Send open threads to a chosen Claude" })
map("n", "<leader>vt", function() M.tour_start() end, { desc = "Walk the review threads" })
map("n", "<leader>vq", M.tour_end, { desc = "End the walk" })
map("n", "<leader>vd", M.diff, { desc = "Diff against base" })
map("n", "]r", function() M.tour_move(1) end, { desc = "Next review thread" })
map("n", "[r", function() M.tour_move(-1) end, { desc = "Previous review thread" })

vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
  group = vim.api.nvim_create_augroup("review_marks", {}),
  callback = function(ev) M.refresh(ev.buf) end,
})

require("which-key").add({ { "<leader>v", group = "review" } })

return M
