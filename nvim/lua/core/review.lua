-- Review in place: comments on lines go to the topic's review.md, and a tour.json written by Claude
-- walks through the parts of a change worth reading. Both live in the topic's folder (bin/workdir).
--
-- review.md entries, one per comment, each a thread (see parse): Claude replies with "→ " entries,
-- Erik follows up with "Erik: " entries; a ticked box is resolved.
--   ## [ ] path/from/root.py:12-14
--   > quoted line
--
--   comment text
--
--   → Claude's reply
--
-- tour.json: { "title", "agent"?, "root", "base", "stops": [{ "file", "line", "end"?, "title", "note" }] }
local M = {}

local ns = vim.api.nvim_create_namespace("review")
local tour_ns = vim.api.nvim_create_namespace("review_tour")
local tour -- the running tour, if any (Tours, below)
local WORK = vim.fs.normalize(vim.env.WORK_HOME or "~/work")

local function in_work(path)
  return path == WORK or vim.startswith(path, WORK .. "/")
end

local function buf_path(buf)
  local name = vim.api.nvim_buf_get_name(buf or 0)
  return name ~= "" and vim.fs.normalize(vim.fn.fnamemodify(name, ":p")) or nil
end

-- The folder that relative paths in review.md and tour.json start from.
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

-- Each block: "## [ ] path:l1[-l2]", quoted lines ("> "), then a thread of entries: Erik's first text
-- (no prefix), Claude's replies ("→ ") and Erik's follow-ups ("Erik: "). An entry runs until the next.
-- State: resolved when ticked, answered when the last entry is Claude's, else open.
local function parse(file)
  local items = {}
  if vim.fn.filereadable(file) == 0 then
    return items
  end
  local cur
  for i, line in ipairs(vim.fn.readfile(file)) do
    local mark, rel, l1, l2 = line:match("^## %[([ xX])%] (.-):(%d+)%-?(%d*)%s*$")
    if mark then
      cur = { done = mark ~= " ", file = rel, line = tonumber(l1), ["end"] = tonumber(l2) or tonumber(l1),
              quote = {}, entries = {}, lnum = i, last = i }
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
    end
  end
  for _, c in ipairs(items) do
    for _, e in ipairs(c.entries) do
      while #e.lines > 0 and e.lines[#e.lines] == "" do
        table.remove(e.lines)
      end
    end
    local first, last = c.entries[1], c.entries[#c.entries]
    c.text = first and first.who == "erik" and first.lines or {}
    c.state = c.done and "resolved" or ((last and last.who == "claude") and "answered" or "open")
  end
  return items
end

local function block_lines(c)
  local out = { ("## [%s] %s:%s"):format(c.done and "x" or " ", c.file, range_label(c.line, c["end"])) }
  vim.list_extend(out, c.quote)
  table.insert(out, "")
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
  for _, b in ipairs(parse(file)) do
    if b.file == c.file and b.line == c.line and b["end"] == c["end"] then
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
  local rel = relpath(root_of(path), path)
  local count = vim.api.nvim_buf_line_count(buf)
  for _, c in ipairs(parse(dir .. "/review.md")) do
    if c.file == rel and c["end"] <= count then
      local st = STYLE[c.state]
      local virt
      if not vim.g.review_inline and c.state ~= "resolved" then
        local last = c.entries[#c.entries]
        local first = (last and last.lines[1]) or ""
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

local function write_comment(file, path, l1, l2, body)
  local root = root_of(path)
  local out = {}
  if vim.fn.filereadable(file) == 0 then
    out = { "# Review", "", "Root: " .. root, "" }
  end
  local lines = vim.api.nvim_buf_get_lines(0, l1 - 1, l2, false)
  table.insert(out, ("## [ ] %s:%d%s"):format(relpath(root, path), l1, l2 > l1 and ("-" .. l2) or ""))
  for i = 1, math.min(#lines, 6) do
    table.insert(out, "> " .. lines[i])
  end
  if #lines > 6 then
    table.insert(out, "> …")
  end
  table.insert(out, "")
  vim.list_extend(out, body)
  table.insert(out, "")
  vim.fn.writefile(out, file, "a")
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
    end,
  })
end

local function comment_here(file, path)
  local rel = relpath(root_of(path), path)
  local l = vim.fn.line(".")
  local found
  for _, c in ipairs(parse(file)) do
    if c.file == rel and c.line <= l and l <= c["end"] then
      found = c
    end
  end
  return found
end

-- Claude sessions to send to. The default is the session that wrote the topic's tour ("agent" in
-- tour.json, an Orca terminal handle), then the only Claude session in this worktree. `pick` (or no
-- default) asks, listing those first. Calls `cb(terminal)`.
local function pick_agent(file, path, pick, cb)
  local res = vim.system({ "orca", "terminal", "list", "--json" }, { text = true }):wait()
  local ok, data = pcall(vim.json.decode, res.stdout or "")
  if not ok then
    vim.notify("orca terminal list failed", vim.log.levels.ERROR)
    return
  end
  -- The running tour names its author; that beats a tour.json next to review.md, which may be
  -- missing when the tour lives in another topic folder.
  local author = tour and tour.agent or nil
  local tour_file = vim.fs.dirname(file) .. "/tour.json"
  if not author and vim.fn.filereadable(tour_file) == 1 then
    local tok, t = pcall(vim.json.decode, table.concat(vim.fn.readfile(tour_file), "\n"))
    author = tok and type(t) == "table" and t.agent or nil
  end
  local root = root_of(path)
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

-- Hands one comment to Claude's chat to talk through; the thread gets the outcome afterwards.
local function discuss(file, path, c)
  local lines = {
    ("Erik wants to talk through his review comment on %s:%s (in %s)."):format(
      c.file, range_label(c.line, c["end"]), file),
    "Explain it here in chat and discuss until he's satisfied. Then add a short `→` outcome to the end",
    "of that block in review.md, without ticking it.",
    "",
  }
  vim.list_extend(lines, thread_text(c, true))
  pick_agent(file, path, false, function(t)
    deliver(t, table.concat(lines, "\n"), ": switch to its tab to talk")
  end)
end

-- The comment on the cursor line. With no reply yet, the box edits Erik's text; otherwise it shows
-- the thread and the box adds a follow-up. <C-d> takes it to Claude's chat, <C-x> resolves it.
function M.view()
  local file, path = review_file(0)
  if not file then
    return
  end
  local found = comment_here(file, path)
  if not found then
    vim.notify("No comment on this line")
    return
  end
  local src = vim.api.nvim_get_current_buf()
  local fresh = #found.entries <= 1
  edit_box({
    title = (" %s %s · %s "):format(STYLE[found.state].sign, found.state, range_label(found.line, found["end"])),
    footer = (" <C-s> %s · <C-d> discuss in chat · <C-x> %s · q close "):format(
      fresh and "save" or "reply", found.done and "reopen" or "resolve"),
    lines = fresh and found.text or {},
    reply = not fresh and thread_text(found) or nil,
    insert = not fresh,
    on_save = function(body)
      update_comment(file, found, function(c)
        if fresh then
          c.entries = { { who = "erik", lines = body } }
        else
          table.insert(c.entries, { who = "erik", lines = body })
        end
        c.done = false
      end)
      M.refresh(src)
    end,
    keys = {
      ["<C-d>"] = function(body)
        -- What Erik typed joins the thread first (a follow-up, or his edited text), so chat sees it.
        if body and not (fresh and vim.deep_equal(body, found.text)) then
          update_comment(file, found, function(c)
            if fresh then
              c.entries = { { who = "erik", lines = body } }
            else
              table.insert(c.entries, { who = "erik", lines = body })
            end
            c.done = false
          end)
          M.refresh(src)
          found = comment_here(file, path) or found
        end
        discuss(file, path, found)
      end,
      ["<C-x>"] = function()
        update_comment(file, found, function(c) c.done = not c.done end)
        M.refresh(src)
      end,
    },
  })
end

function M.resolve()
  local file, path = review_file(0)
  local found = file and comment_here(file, path)
  if not found then
    vim.notify("No comment on this line")
    return
  end
  update_comment(file, found, function(c) c.done = not c.done end)
  M.refresh(0)
end

function M.open_review()
  local file = review_file(0)
  if file then
    vim.cmd("split " .. vim.fn.fnameescape(file))
  end
end

-- Every comment, answered first, then open, then resolved; the preview shows the whole thread.
function M.list()
  local file, path = review_file(0)
  if not file then
    return
  end
  local root = root_of(path)
  for _, line in ipairs(vim.fn.readfile(file, "", 4)) do
    root = line:match("^Root: (.+)$") or root
  end
  local order = { answered = 1, open = 2, resolved = 3 }
  local comments = parse(file)
  for i, c in ipairs(comments) do
    c.idx = i
  end
  table.sort(comments, function(a, b)
    if order[a.state] ~= order[b.state] then
      return order[a.state] < order[b.state]
    end
    return a.idx < b.idx
  end)
  local items = {}
  for _, c in ipairs(comments) do
    local last = c.entries[#c.entries]
    local summary = (c.state == "answered" and "→ " or "") .. ((last and last.lines[1]) or "")
    local label = ("%s:%s"):format(c.file, range_label(c.line, c["end"]))
    local preview = { ("## %s %s · %s"):format(STYLE[c.state].sign, c.state, label), "" }
    vim.list_extend(preview, thread_text(c, true))
    table.insert(items, {
      text = label .. " " .. summary, file = root .. "/" .. c.file, pos = { c.line, 0 },
      state = c.state, label = label, summary = summary,
      preview = { text = table.concat(preview, "\n"), ft = "markdown", loc = false },
    })
  end
  if #items == 0 then
    vim.notify("No review comments")
    return
  end
  Snacks.picker({
    title = "Review comments",
    items = items,
    preview = "preview",
    sort = { fields = { "score:desc", "idx" } },
    format = function(item)
      local st = STYLE[item.state]
      return { { st.sign .. " ", st.hl }, { item.label, "SnacksPickerFile" }, { "  " }, { item.summary, st.hl } }
    end,
    -- Jump to the comment and open its thread box straight away.
    confirm = function(picker, item)
      picker:close()
      if not item then
        return
      end
      -- The picker gives focus back to the old window on a scheduled callback; go after it.
      vim.schedule(function()
        vim.schedule(function()
          vim.cmd("edit " .. vim.fn.fnameescape(item.file))
          vim.api.nvim_win_set_cursor(0, { item.pos[1], 0 })
          vim.cmd("normal! zz")
          M.view()
        end)
      end)
    end,
  })
end

-- Jumps to the next (or previous) comment in this file.
function M.jump(step)
  local file, path = review_file(0)
  if not file then
    return
  end
  local rel = relpath(root_of(path), path)
  local l = vim.fn.line(".")
  local lines = {}
  for _, c in ipairs(parse(file)) do
    if c.file == rel then
      table.insert(lines, c.line)
    end
  end
  table.sort(lines)
  local target
  for _, x in ipairs(lines) do
    if step > 0 and x > l and not target then
      target = x
    elseif step < 0 and x < l then
      target = x
    end
  end
  if target then
    vim.api.nvim_win_set_cursor(0, { target, 0 })
  else
    vim.notify("No more comments in this file")
  end
end

function M.send(pick)
  local file, path = review_file(0)
  if not file or vim.fn.filereadable(file) == 0 then
    vim.notify("No review comments yet", vim.log.levels.WARN)
    return
  end
  local message = ("Review comments are ready in %s: work through the open ones."):format(file)
  pick_agent(file, path, pick, function(t) deliver(t, message) end)
end

-- Tours -----------------------------------------------------------------------------------------

-- tour: { title, root, base, stops, i, agent, win, buf, code_win, saved_wrap } (declared at the top)

-- The tour note sits in its own split on the right, not a float, so it never covers the code it
-- talks about. Long code lines wrap in the code window while the tour runs.
local function show_stop()
  local s = tour.stops[tour.i]
  local file = s.file:sub(1, 1) == "/" and s.file or (tour.root .. "/" .. s.file)
  if tour.code_win and vim.api.nvim_win_is_valid(tour.code_win) then
    vim.api.nvim_set_current_win(tour.code_win)
  end
  tour.code_win = vim.api.nvim_get_current_win()
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  local cw = vim.wo[tour.code_win]
  tour.saved_wrap = tour.saved_wrap or { wrap = cw.wrap, linebreak = cw.linebreak, breakindent = cw.breakindent }
  cw.wrap, cw.linebreak, cw.breakindent = true, true, true
  local last = vim.api.nvim_buf_line_count(0)
  local l1 = math.min(s.line or 1, last)
  local l2 = math.min(s["end"] or l1, last)
  vim.api.nvim_win_set_cursor(0, { l1, 0 })
  vim.cmd("normal! zvzt")
  vim.api.nvim_buf_clear_namespace(0, tour_ns, 0, -1)
  vim.api.nvim_buf_set_extmark(0, tour_ns, l1 - 1, 0, { end_row = l2, hl_group = "CursorLine", hl_eol = true })

  local text = { ("**%d/%d  %s**"):format(tour.i, #tour.stops, s.title or s.file), "" }
  vim.list_extend(text, vim.split(s.note or "", "\n"))
  vim.list_extend(text, { "", "_]r [r · Space v: c comment, s send, T stops, q end_" })
  if not (tour.buf and vim.api.nvim_buf_is_valid(tour.buf)) then
    tour.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[tour.buf].filetype = "markdown"
    vim.keymap.set("n", "q", function() M.tour_end() end, { buffer = tour.buf, desc = "End the tour" })
  end
  vim.api.nvim_buf_set_lines(tour.buf, 0, -1, false, text)
  local width = math.max(44, math.min(72, math.floor(vim.o.columns * 0.33)))
  if not (tour.win and vim.api.nvim_win_is_valid(tour.win)) then
    tour.win = vim.api.nvim_open_win(tour.buf, false, { split = "right", win = -1, width = width })
    local w = vim.wo[tour.win]
    w.wrap, w.linebreak, w.number, w.relativenumber = true, true, false, false
    w.signcolumn, w.foldcolumn, w.winfixwidth, w.cursorline = "no", "0", true, false
    w.winbar = " " .. (tour.title or "tour"):gsub("%%", "%%%%")
  end
  vim.api.nvim_win_set_width(tour.win, width)
  vim.api.nvim_win_call(tour.win, function() vim.cmd("normal! gg") end)
end

-- Starts the topic's tour, or the tour in `file` (as `ov --tour` does).
function M.tour_start(file)
  local path = file or buf_path(0) or (vim.fn.getcwd() .. "/.")
  if not file then
    local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
    file = dir and (dir .. "/tour.json")
  end
  if not file or vim.fn.filereadable(file) == 0 then
    vim.notify("No tour for this topic: ask Claude for one", vim.log.levels.WARN)
    return
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
  if not ok or type(data.stops) ~= "table" or #data.stops == 0 then
    vim.notify("tour.json has no stops", vim.log.levels.ERROR)
    return
  end
  M.tour_end()
  tour = { title = data.title, root = data.root or root_of(path), base = data.base, stops = data.stops, i = 1,
           agent = data.agent }
  if tour.base then
    -- Signs show what changed against the base, not against the index.
    pcall(require("gitsigns").change_base, tour.base, true)
  end
  show_stop()
end

function M.tour_move(step)
  if not tour then
    return false
  end
  if step > 0 and tour.i == #tour.stops then
    return M.tour_finish()
  end
  tour.i = math.max(1, math.min(#tour.stops, tour.i + step))
  show_stop()
  return true
end

-- ]r past the last stop: offer to send the open comments and end the tour.
function M.tour_finish()
  local file = review_file(0)
  local open = 0
  for _, c in ipairs(file and parse(file) or {}) do
    open = open + (c.state == "open" and 1 or 0)
  end
  local question = open > 0
      and ("Send %d comment%s to Claude and end the tour?"):format(open, open == 1 and "" or "s")
      or "No open comments. End the tour?"
  if vim.fn.confirm(question, "&Yes\n&No", 2) ~= 1 then
    return true
  end
  M.tour_end()
  if open > 0 then
    M.send()
  end
  return true
end

function M.tour_pick()
  if not tour then
    return M.tour_start()
  end
  vim.ui.select(tour.stops, {
    prompt = tour.title or "Tour",
    format_item = function(s) return ("%s  %s:%d"):format(s.title or "", s.file, s.line or 1) end,
  }, function(_, idx)
    if idx then
      tour.i = idx
      show_stop()
    end
  end)
end

function M.tour_end()
  if not tour then
    return
  end
  if tour.win and vim.api.nvim_win_is_valid(tour.win) then
    vim.api.nvim_win_close(tour.win, true)
  end
  if tour.saved_wrap and tour.code_win and vim.api.nvim_win_is_valid(tour.code_win) then
    for k, v in pairs(tour.saved_wrap) do
      vim.wo[tour.code_win][k] = v
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    vim.api.nvim_buf_clear_namespace(b, tour_ns, 0, -1)
  end
  if tour.base then
    pcall(require("gitsigns").reset_base, true)
  end
  tour = nil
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

-- The diff of this file against the tour's base (or origin/main), side by side.
function M.diff()
  require("gitsigns").diffthis(tour and tour.base or "origin/main", { vertical = true })
end

-- Called by `ov --tour` over the worktree's socket: leaves any float, then starts the tour.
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
map("n", "<leader>vv", M.view, { desc = "Comment thread here: reply, discuss, resolve" })
map("n", "<leader>vx", M.resolve, { desc = "Resolve or reopen the comment here" })
map("n", "<leader>vi", M.toggle_inline, { desc = "Show comment threads inline" })
map("n", "]v", function() M.jump(1) end, { desc = "Next review comment" })
map("n", "[v", function() M.jump(-1) end, { desc = "Previous review comment" })
map("n", "<leader>vf", M.topic_files, { desc = "Files in the topic folder" })
map("n", "<leader>vr", M.open_review, { desc = "Open review.md" })
map("n", "<leader>vl", M.list, { desc = "List all comments" })
map("n", "<leader>vs", function() M.send() end, { desc = "Send comments to Claude" })
map("n", "<leader>vS", function() M.send(true) end, { desc = "Send comments to a chosen Claude" })
map("n", "<leader>vt", function() M.tour_start() end, { desc = "Start tour" })
map("n", "<leader>vT", M.tour_pick, { desc = "Tour stops" })
map("n", "<leader>vq", M.tour_end, { desc = "End tour" })
map("n", "<leader>vd", M.diff, { desc = "Diff against base" })
map("n", "]r", function() M.tour_move(1) end, { desc = "Next tour stop" })
map("n", "[r", function() M.tour_move(-1) end, { desc = "Previous tour stop" })

vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
  group = vim.api.nvim_create_augroup("review_marks", {}),
  callback = function(ev) M.refresh(ev.buf) end,
})

require("which-key").add({ { "<leader>v", group = "review" } })

return M
