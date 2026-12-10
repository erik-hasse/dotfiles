-- Review in place: comments on lines go to the topic's review.md, and a tour.json written by Claude
-- walks through the parts of a change worth reading. Both live in the topic's folder (bin/workdir).
--
-- review.md entries, one per comment; Claude ticks the box and adds a "→" reply line:
--   ## [ ] path/from/root.py:12-14
--   > quoted line
--
--   comment text
--
-- tour.json: { "title", "agent"?, "root", "base", "stops": [{ "file", "line", "end"?, "title", "note" }] }
local M = {}

local ns = vim.api.nvim_create_namespace("review")
local tour_ns = vim.api.nvim_create_namespace("review_tour")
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

-- Each block: "## [ ] path:l1[-l2]", quoted lines ("> "), Erik's text, then Claude's reply ("→ ").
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
              text = {}, quote = {}, reply = {}, lnum = i, last = i }
      table.insert(items, cur)
    elseif cur then
      cur.last = i
      if #cur.reply > 0 or line:match("^→") then
        table.insert(cur.reply, line)
      elseif line:match("^>") and #cur.text == 0 then
        table.insert(cur.quote, line)
      elseif line ~= "" or #cur.text > 0 then
        table.insert(cur.text, line)
      end
    end
  end
  for _, c in ipairs(items) do
    while #c.text > 0 and c.text[#c.text] == "" do
      table.remove(c.text)
    end
    while #c.reply > 0 and c.reply[#c.reply] == "" do
      table.remove(c.reply)
    end
  end
  return items
end

local function review_file(buf)
  local path = buf_path(buf)
  if not path then
    return nil
  end
  local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
  return dir and (dir .. "/review.md"), path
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
    vim.b[buf].review_dir = dir
  end
  local rel = relpath(root_of(path), path)
  local count = vim.api.nvim_buf_line_count(buf)
  for _, c in ipairs(parse(dir .. "/review.md")) do
    if c.file == rel and c.line <= count then
      local first = c.text[1] or ""
      vim.api.nvim_buf_set_extmark(buf, ns, c.line - 1, 0, {
        sign_text = c.done and "✓" or "▍",
        sign_hl_group = c.done and "Comment" or "DiagnosticInfo",
        virt_text = not c.done and { { "  " .. first, "DiagnosticVirtualTextInfo" } } or nil,
      })
    end
  end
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
-- read-only box under it, wrapped; both close together.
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
    rwin = float(rbuf, false, { title = " Claude's reply ", focusable = true })
    vim.wo[rwin].winhighlight = "Normal:Comment"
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
  vim.api.nvim_win_set_config(win, { relative = "editor", row = top, col = col, height = eh })
  if rwin then
    vim.api.nvim_win_set_config(rwin, { relative = "editor", row = top + eh + 2, col = col, height = rh })
  end

  local function close()
    for _, w in ipairs({ win, rwin }) do
      if w and vim.api.nvim_win_is_valid(w) then
        vim.api.nvim_win_close(w, true)
      end
    end
    vim.cmd.stopinsert()
  end
  vim.api.nvim_create_autocmd("WinClosed", { pattern = tostring(win), once = true, callback = close })
  local function save()
    local body = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    close()
    if vim.trim(table.concat(body, "\n")) ~= "" then
      opts.on_save(body)
    end
  end
  vim.keymap.set({ "n", "i" }, "<C-s>", save, { buffer = buf })
  vim.keymap.set("n", "<CR>", save, { buffer = buf })
  vim.keymap.set("n", "q", close, { buffer = buf })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf })
  if rwin then
    local rbuf = vim.api.nvim_win_get_buf(rwin)
    vim.keymap.set("n", "q", function() vim.api.nvim_set_current_win(win) end, { buffer = rbuf })
  end
  if opts.insert then
    vim.cmd.startinsert()
  end
end

local function range_label(l1, l2)
  return ("%d%s"):format(l1, l2 > l1 and ("-" .. l2) or "")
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

-- Rewrites one block of review.md with new text; reopens it if it was ticked.
local function rewrite_comment(file, c, body)
  local lines = vim.fn.readfile(file)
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
  local block = { ("## [ ] %s:%s"):format(fresh.file, range_label(fresh.line, fresh["end"])) }
  vim.list_extend(block, fresh.quote)
  table.insert(block, "")
  vim.list_extend(block, body)
  if #fresh.reply > 0 then
    vim.list_extend(block, fresh.reply)
  end
  table.insert(block, "")
  local out = vim.list_slice(lines, 1, fresh.lnum - 1)
  vim.list_extend(out, block)
  vim.list_extend(out, vim.list_slice(lines, fresh.last + 1))
  vim.fn.writefile(out, file)
end

-- Shows the comment on the cursor line, with Claude's reply, and lets Erik edit his text.
function M.view()
  local file, path = review_file(0)
  if not file then
    return
  end
  local rel = relpath(root_of(path), path)
  local l = vim.fn.line(".")
  local found
  for _, c in ipairs(parse(file)) do
    if c.file == rel and c.line <= l and l <= c["end"] then
      found = c
    end
  end
  if not found then
    vim.notify("No comment on this line")
    return
  end
  local src = vim.api.nvim_get_current_buf()
  edit_box({
    title = (" %s comment on %s "):format(found.done and "✓" or "▍", range_label(found.line, found["end"])),
    footer = found.done and " <C-s> save, reopens it · q close " or " <C-s> save · q close ",
    lines = found.text, reply = found.reply,
    on_save = function(body)
      rewrite_comment(file, found, body)
      M.refresh(src)
    end,
  })
end

function M.open_review()
  local file = review_file(0)
  if file then
    vim.cmd("split " .. vim.fn.fnameescape(file))
  end
end

function M.list()
  local file, path = review_file(0)
  if not file then
    return
  end
  local root = root_of(path)
  for _, line in ipairs(vim.fn.readfile(file, "", 4)) do
    root = line:match("^Root: (.+)$") or root
  end
  local items = {}
  for _, c in ipairs(parse(file)) do
    if not c.done then
      table.insert(items, { filename = root .. "/" .. c.file, lnum = c.line, text = c.text[1] or "" })
    end
  end
  if #items == 0 then
    vim.notify("No open review comments")
    return
  end
  vim.fn.setqflist({}, " ", { title = "Review comments", items = items })
  Snacks.picker.qflist()
end

-- Tells a Claude session that the comments are ready. The default target is the session that wrote
-- the topic's tour ("agent" in tour.json, an Orca terminal handle), then the only Claude session in
-- this worktree. `pick` (or no default) asks, listing those first.
function M.send(pick)
  local file, path = review_file(0)
  if not file or vim.fn.filereadable(file) == 0 then
    vim.notify("No review comments yet", vim.log.levels.WARN)
    return
  end
  local res = vim.system({ "orca", "terminal", "list", "--json" }, { text = true }):wait()
  local ok, data = pcall(vim.json.decode, res.stdout or "")
  if not ok then
    vim.notify("orca terminal list failed", vim.log.levels.ERROR)
    return
  end
  local author
  local tour_file = vim.fs.dirname(file) .. "/tour.json"
  if vim.fn.filereadable(tour_file) == 1 then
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
  local message = ("Review comments are ready in %s: work through the open ones."):format(file)
  local function deliver(t)
    -- claude-send posts to the session's inbox socket, falling back to typing into its terminal.
    vim.system({ "claude-send", t.handle, message }, { text = true },
      vim.schedule_wrap(function(r)
        if r.code ~= 0 then
          return vim.notify("Send failed: " .. (r.stderr or ""), vim.log.levels.ERROR)
        end
        vim.notify(("Sent to %s (%s)"):format(t.title, vim.trim(r.stdout or "")))
      end))
  end
  if default and not pick then
    return deliver(default)
  end
  local function rank(t)
    return t == default and 0 or (t.worktreePath == root and 1 or 2)
  end
  table.sort(agents, function(a, b) return rank(a) < rank(b) end)
  vim.ui.select(agents, {
    prompt = "Send to which Claude?",
    format_item = function(t)
      return ("%s%s  (%s)"):format(t == default and "★ " or "", t.title, vim.fs.basename(t.worktreePath))
    end,
  }, function(t)
    if t then
      deliver(t)
    end
  end)
end

-- Tours -----------------------------------------------------------------------------------------

local tour -- { title, root, base, stops, i, win, buf }

local function show_stop()
  local s = tour.stops[tour.i]
  local file = s.file:sub(1, 1) == "/" and s.file or (tour.root .. "/" .. s.file)
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  local last = vim.api.nvim_buf_line_count(0)
  local l1 = math.min(s.line or 1, last)
  local l2 = math.min(s["end"] or l1, last)
  vim.api.nvim_win_set_cursor(0, { l1, 0 })
  vim.cmd("normal! zvzt")
  vim.api.nvim_buf_clear_namespace(0, tour_ns, 0, -1)
  vim.api.nvim_buf_set_extmark(0, tour_ns, l1 - 1, 0, { end_row = l2, hl_group = "CursorLine", hl_eol = true })

  local text = { ("%d/%d  %s"):format(tour.i, #tour.stops, s.title or s.file), "" }
  vim.list_extend(text, vim.split(s.note or "", "\n"))
  local width = math.min(64, math.floor(vim.o.columns * 0.4))
  if not (tour.buf and vim.api.nvim_buf_is_valid(tour.buf)) then
    tour.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[tour.buf].filetype = "markdown"
  end
  vim.api.nvim_buf_set_lines(tour.buf, 0, -1, false, text)
  local cfg = {
    relative = "editor", anchor = "NE", row = 1, col = vim.o.columns - 1, width = width, height = 1,
    border = "rounded", focusable = true,
    title = " " .. (tour.title or "tour") .. " ", title_pos = "left",
    footer = " ]r [r · Space v: c comment, s send, T stops ", footer_pos = "right",
  }
  if tour.win and vim.api.nvim_win_is_valid(tour.win) then
    vim.api.nvim_win_set_config(tour.win, cfg)
  else
    tour.win = vim.api.nvim_open_win(tour.buf, false, vim.tbl_extend("force", cfg, { style = "minimal" }))
    vim.wo[tour.win].wrap = true
    vim.wo[tour.win].linebreak = true
  end
  -- Measure after wrapping, so linebreak and the window's real text width are counted.
  local height = vim.api.nvim_win_text_height(tour.win, {}).all
  vim.api.nvim_win_set_height(tour.win, math.min(height, math.floor(vim.o.lines / 2)))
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
  tour = { title = data.title, root = data.root or root_of(path), base = data.base, stops = data.stops, i = 1 }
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
    open = open + (c.done and 0 or 1)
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
map("n", "<leader>vv", M.view, { desc = "View or edit the comment here" })
map("n", "<leader>vf", M.topic_files, { desc = "Files in the topic folder" })
map("n", "<leader>vr", M.open_review, { desc = "Open review.md" })
map("n", "<leader>vl", M.list, { desc = "List open comments" })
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
