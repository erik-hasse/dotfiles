-- Review in place. A review is the topic's review.md (bin/workdir): a list of threads, each anchored
-- to lines of the worktree. Claude starts some threads as tour stops; Erik starts the rest with
-- comments on lines. One panel, a split on the right, shows one thread at a time; every action
-- (]r / [r, Space v v, Space v c, Space v l) opens the panel on its thread, and Erik writes in a box
-- at the panel's foot.
--
--   # Review: <title>
--   Root: /abs/worktree
--   Base: <ref the change is measured against>      (optional)
--   Agent: <Orca terminal handle of the author>      (optional)
--   Root dd: /abs/other/worktree                     (optional, any number: a named root)
--   Base dd: <ref for that root>                     (optional)
--
--   ## [ ] path/from/root.py:12-40 · Frozen dataclass or Pydantic here?
--   → Claude's note: a stop is a thread whose first entry is Claude's.
--
--   ## [ ] dd:path/from/other/worktree.py:7 · A stop in the named root "dd"
--   → An absolute path works as well.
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
-- comment goes after the last stop above it in the same file, so file order is reading order. Its
-- path is "<name>:rel" under a named root, relative under Root:, else absolute.
--
-- Signs and Space v D measure each buffer against the base of the root that holds it ("Base:" for
-- Root:, "Base <name>:" for a named root, else none). If that commit is not in the root's repo, or
-- there is no base, they use the merge-base of HEAD with origin/main.
local M = {}

local ns = vim.api.nvim_create_namespace("review")
local hl_ns = vim.api.nvim_create_namespace("review_current")
local WORK = vim.fs.normalize(vim.env.WORK_HOME or "~/work")

-- The open review, if any: { file, root, base, roots, bases, agent, title, key, draft, win, buf,
-- code_win, saved_wrap, bases_of, based }. `roots` and `bases` map a root's name to its path and ref;
-- `bases_of` caches each repo root's resolved base; `based` lists buffers whose gitsigns base we set.
-- `key` names the thread in the panel; `draft` is a comment being written ({ file, path, root, l1, l2, quote }).
local R

local function in_work(path)
  return path == WORK or vim.startswith(path, WORK .. "/")
end

local function buf_path(buf)
  local name = vim.api.nvim_buf_get_name(buf or 0)
  return name ~= "" and vim.fs.normalize(vim.fn.fnamemodify(name, ":p")) or nil
end

-- The folder that relative paths start from, when review.md has no Root: line.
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

-- The named root (of `roots`, name -> path) that holds `file`, the innermost if several do.
local function named_root(roots, file)
  local best
  for name, r in pairs(roots or {}) do
    if vim.fs.relpath(r, file) and (not best or #r > #roots[best]) then
      best = name
    end
  end
  return best
end

-- A stop path to its file: "<name>:rel" against a named root, a relative path against `root`.
-- "<name>:" counts only for a declared name, so "a.py:3" stays a path.
local function stop_file(roots, root, p)
  local name, rest = p:match("^([^/:]+):(.*)$")
  if name and roots and roots[name] then
    return vim.fs.normalize(roots[name] .. "/" .. rest)
  end
  return vim.fs.normalize(p:sub(1, 1) == "/" and p or (root .. "/" .. p))
end

-- A file to its stop path: the inverse of stop_file; absolute outside every root.
local function stop_path(roots, root, file)
  local name = named_root(roots, file)
  return name and (name .. ":" .. vim.fs.relpath(roots[name], file)) or relpath(root, file)
end

local function range_label(l1, l2)
  return ("%d%s"):format(l1, l2 > l1 and ("-" .. l2) or "")
end

-- review.md --------------------------------------------------------------------------------------

-- Each block: "## [ ] path:l1[-l2]" with an optional " · title", quoted lines ("> "), then entries:
-- Claude's ("→ "), Erik's first text (no prefix) and his follow-ups ("Erik: "). An entry runs until
-- the next. A stop is a block whose first entry is Claude's.
-- State: resolved when ticked; a stop with only its note is "stop"; answered when the last entry is
-- Claude's; else open. Returns the blocks and the header fields (root, base, agent, title).
local function parse(file)
  local items, meta = {}, { roots = {}, bases = {} }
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
      local kind, name, value = line:match("^(%a+) ([^/:%s]+):%s*(.-)%s*$")
      if kind == "Root" or kind == "Base" then
        local t = kind == "Root" and meta.roots or meta.bases
        t[name] = t[name] or (kind == "Root" and vim.fs.normalize(value) or value)
      end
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
    -- Erik's own comment that nobody answered yet: he edits it rather than replying to himself.
    c.own = not c.stop and #c.entries <= 1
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

-- Reads the block for `c` afresh, lets `change` modify it, writes it back in place, and returns it.
local function update_thread(file, c, change)
  local fresh
  local want = key_of(c)
  for _, b in ipairs(parse(file)) do
    if not fresh and key_of(b) == want then
      fresh = b
    end
  end
  if not fresh then
    vim.notify("That thread is no longer in review.md", vim.log.levels.ERROR)
    return nil
  end
  change(fresh)
  local lines = vim.fn.readfile(file)
  local out = vim.list_slice(lines, 1, fresh.lnum - 1)
  vim.list_extend(out, block_lines(fresh))
  vim.list_extend(out, vim.list_slice(lines, fresh.last + 1))
  vim.fn.writefile(out, file)
  return fresh
end

-- Adds Erik's comment and returns its key. It goes after the last stop above it in the same file
-- (before the next stop), so reading review.md in order follows the tour; otherwise at the end.
local function write_comment(file, d, body)
  local items, meta = parse(file)
  local lines = vim.fn.filereadable(file) == 1 and vim.fn.readfile(file)
      or { "# Review", "", "Root: " .. d.root, "" }
  local c = { file = d.file, line = d.l1, ["end"] = d.l2, quote = d.quote, entries = { { who = "erik", lines = body } } }
  local block = block_lines(c)
  local after
  for k, b in ipairs(items) do
    if b.stop and stop_file(meta.roots, meta.root or d.root, b.file) == d.path and b.line <= d.l1 then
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
  return key_of(c)
end

-- The thread as markdown: the panel and the list's preview.
local function thread_text(c)
  local out = {}
  if #c.quote > 0 then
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

-- The review.md for a buffer: in ~/work, the folder it sits in; in a worktree, its topic folder.
local function review_file(buf)
  local path = buf_path(buf)
  if not path then
    return nil
  end
  local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
  return dir and (dir .. "/review.md"), path
end

local STYLE = {
  stop = { sign = "◆", hl = "Special", virt = "Comment" },
  open = { sign = "▍", hl = "DiagnosticInfo", virt = "DiagnosticVirtualTextInfo" },
  answered = { sign = "↩", hl = "DiagnosticHint", virt = "DiagnosticVirtualTextHint" },
  resolved = { sign = "✓", hl = "Comment", virt = "Comment" },
}

local function label_of(c)
  return ("%s:%s%s"):format(c.file, range_label(c.line, c["end"]), c.title and (" · " .. c.title) or "")
end

-- Marks in code buffers ---------------------------------------------------------------------------

local render -- the panel's renderer, below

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
    if R and vim.fs.dirname(R.file) == dir then
      render()
    end
  end))
end

-- A sign on each thread's first line, and its latest line at the end of the line.
function M.refresh(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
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
      return -- no topic folder yet, so no threads
    end
  end
  vim.b[buf].review_dir = dir
  watch(dir)
  local items, meta = parse(dir .. "/review.md")
  local root = meta.root or root_of(path)
  local count = vim.api.nvim_buf_line_count(buf)
  for _, c in ipairs(items) do
    if stop_file(meta.roots, root, c.file) == path and c["end"] <= count then
      local st = STYLE[c.state]
      local virt
      if c.state ~= "resolved" then
        local last = c.entries[#c.entries]
        local text = c.state == "stop" and (c.title or "") or ((last and last.lines[1]) or "")
        virt = { { "  " .. (c.state == "answered" and "→ " or "") .. text, st.virt } }
      end
      vim.api.nvim_buf_set_extmark(buf, ns, c.line - 1, 0, { sign_text = st.sign, sign_hl_group = st.hl, virt_text = virt })
    end
  end
end

-- Claude ------------------------------------------------------------------------------------------

-- The Claude session to send to: the review's author ("Agent:", an Orca terminal handle), then the
-- only Claude session in the review's worktree. `pick` (or no default) asks, listing those first.
local function pick_agent(pick, cb)
  local res = vim.system({ "orca", "terminal", "list", "--json" }, { text = true }):wait()
  local ok, data = pcall(vim.json.decode, res.stdout or "")
  if not ok then
    vim.notify("orca terminal list failed", vim.log.levels.ERROR)
    return
  end
  local agents, default, here = {}, nil, {}
  for _, t in ipairs(data.result.terminals) do
    if t.agentIdentity == "claude" and t.connected then
      if t.handle == R.agent then
        default = t
      elseif t.worktreePath == R.root then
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
    return t == default and 0 or (t.worktreePath == R.root and 1 or 2)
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
      vim.notify(("Sent to %s%s"):format(t.title, after or ""))
    end))
end

-- The panel ---------------------------------------------------------------------------------------

local function threads()
  local items, meta = parse(R.file)
  local idx
  for k, c in ipairs(items) do
    if key_of(c) == R.key then
      idx = k
    end
  end
  return items, meta, idx
end

local function current()
  local items, _, idx = threads()
  return idx and items[idx] or nil
end

local function panel_valid()
  return R ~= nil and R.win ~= nil and vim.api.nvim_win_is_valid(R.win)
end

-- The window the code shows in: the last one used, else any normal window but the panel.
local function code_window()
  if R.code_win and vim.api.nvim_win_is_valid(R.code_win) and R.code_win ~= R.win then
    return R.code_win
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if w ~= R.win and vim.api.nvim_win_get_config(w).relative == "" then
      return w
    end
  end
  return vim.api.nvim_get_current_win()
end

local function git(root, args)
  local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
  return res.code == 0 and vim.trim(res.stdout) or nil
end

-- The base for `file`: that of the root holding it, if its repo has the commit, else the merge-base
-- of HEAD with origin/main. Cached per root; nil outside git.
local function base_for(file)
  local name = named_root(R.roots, file)
  local root, base = R.roots[name], R.bases[name]
  if not name then
    root = vim.fs.relpath(R.root, file) and R.root or vim.fs.root(file, ".git")
    base = root == R.root and R.base or nil
  end
  if not root then
    return nil
  end
  if R.bases_of[root] == nil then
    local ok = base and git(root, { "rev-parse", "--verify", "--quiet", base .. "^{commit}" })
    R.bases_of[root] = ok and base or git(root, { "merge-base", "HEAD", "origin/main" }) or false
  end
  return R.bases_of[root] or nil
end

-- Points gitsigns' signs in `buf` (only that buffer) at its base. A no-op until gitsigns has
-- attached; the GitSignsUpdate autocmd below calls again once it has.
local function apply_base(buf)
  local file = R and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "" and buf_path(buf)
  local bc = file and require("gitsigns.cache").cache[buf]
  local base = bc and base_for(file)
  if base and bc.git_obj.revision ~= base then
    R.based[buf] = true
    vim.api.nvim_buf_call(buf, function() pcall(require("gitsigns").change_base, base) end)
  end
end

-- Highlights the thread's lines in the code window. With `jump`, first opens its file there with its
-- first line at the top.
local function show_code(c, jump)
  local w = code_window()
  R.code_win = w
  local file = stop_file(R.roots, R.root, c.file)
  if jump then
    vim.api.nvim_set_current_win(w)
    if buf_path(0) ~= file then
      vim.cmd("edit " .. vim.fn.fnameescape(file))
    end
    apply_base(vim.api.nvim_get_current_buf())
    local cw = vim.wo[w]
    -- Saved per buffer: the restore at close must not give another buffer in this window (the
    -- board, say) the code buffer's nowrap.
    R.saved_wrap = R.saved_wrap or {}
    local b = vim.api.nvim_win_get_buf(w)
    R.saved_wrap[b] = R.saved_wrap[b] or { wrap = cw.wrap, linebreak = cw.linebreak, breakindent = cw.breakindent }
    cw.wrap, cw.linebreak, cw.breakindent = true, true, true
    vim.api.nvim_win_set_cursor(0, { math.min(c.line, vim.api.nvim_buf_line_count(0)), 0 })
    vim.cmd("normal! zvzt")
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    vim.api.nvim_buf_clear_namespace(b, hl_ns, 0, -1)
  end
  local b = vim.api.nvim_win_get_buf(w)
  if buf_path(b) == file then
    local last = vim.api.nvim_buf_line_count(b)
    local l1, l2 = math.min(c.line, last), math.min(c["end"], last)
    vim.api.nvim_buf_set_extmark(b, hl_ns, l1 - 1, 0, { end_row = l2, hl_group = "CursorLine", hl_eol = true })
  end
end

local HELP = "_]r [r move · Space v: v reply · x resolve · d discuss · c comment · s send · t close_"

-- Writes the current thread (or the comment being drafted) into the panel, opening the panel if
-- needed. With `jump`, also brings the thread's code into view.
render = function(jump)
  if not R then
    return
  end
  local items, meta, idx = threads()
  R.root = meta.root or R.root
  R.base, R.agent, R.title = meta.base or R.base, meta.agent or R.agent, meta.title or R.title
  R.roots, R.bases = meta.roots, meta.bases
  local text
  if R.draft then
    local d = R.draft
    text = { "**New comment**", "", ("`%s:%s`"):format(d.file, range_label(d.l1, d.l2)), "" }
    vim.list_extend(text, d.quote)
  elseif #items == 0 then
    text = { "**No threads yet**", "", "Space v c on a line starts one." }
  else
    idx = idx or 1
    local c = items[idx]
    R.key = key_of(c)
    local st = STYLE[c.state]
    local head = c.title or (c.state == "open" and "comment" or c.state)
    text = { ("**%d/%d  %s %s**"):format(idx, #items, st.sign, head), "" }
    table.insert(text, ("`%s:%s`%s"):format(c.file, range_label(c.line, c["end"]),
                                            c.title and ("  _" .. c.state .. "_") or ""))
    table.insert(text, "")
    vim.list_extend(text, thread_text(c))
    show_code(c, jump)
  end
  vim.list_extend(text, { "", HELP })

  if not (R.buf and vim.api.nvim_buf_is_valid(R.buf)) then
    R.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[R.buf].filetype = "markdown"
    -- No single-letter keys here: the Space v keys work in the panel as in the code.
  end
  vim.bo[R.buf].modifiable = true
  vim.api.nvim_buf_set_lines(R.buf, 0, -1, false, text)
  vim.bo[R.buf].modifiable = false
  local width = math.max(44, math.min(72, math.floor(vim.o.columns * 0.33)))
  if not panel_valid() then
    R.win = vim.api.nvim_open_win(R.buf, false, { split = "right", win = -1, width = width })
    local w = vim.wo[R.win]
    w.wrap, w.linebreak, w.number, w.relativenumber = true, true, false, false
    w.signcolumn, w.foldcolumn, w.winfixwidth, w.cursorline = "no", "0", true, false
    local win = R.win
    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(win), once = true,
      callback = function()
        vim.schedule(function()
          if R and R.win == win then
            M.close()
          end
        end)
      end,
    })
  end
  vim.wo[R.win].winbar = " " .. (R.title or "Review"):gsub("%%", "%%%%")
  vim.api.nvim_win_set_width(R.win, width)
  if jump then
    vim.api.nvim_win_call(R.win, function() vim.cmd("normal! gg") end)
  end
end

-- Makes `file` (a review.md, or its folder) the open review. An open review of that file stays.
local function ensure(file)
  file = vim.fs.normalize(file)
  if vim.fn.isdirectory(file) == 1 then
    file = file .. "/review.md"
  end
  if R and R.file == file then
    return
  end
  M.close()
  local _, meta = parse(file)
  local code = buf_path(0)
  R = { file = file, root = meta.root or (code and root_of(code)) or vim.fs.dirname(file), base = meta.base,
        roots = meta.roots, bases = meta.bases, bases_of = {}, based = {},
        agent = meta.agent, title = meta.title, code_win = vim.api.nvim_get_current_win() }
  -- Signs show what changed against the base, not against the index.
  apply_base(vim.api.nvim_get_current_buf())
end

-- The box at the panel's foot where Erik writes. <C-s> (or <CR> in normal mode) saves, q or <Esc>
-- cancels; `keys` maps more keys to fn(body). `on_close` runs however it closes.
local function input(opts)
  render()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = "markdown"
  local lines = opts.lines or {}
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local pw, ph = vim.api.nvim_win_get_width(R.win), vim.api.nvim_win_get_height(R.win)
  local height = math.max(3, math.min(10, #lines + 2))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "win", win = R.win, row = math.max(0, ph - height - 2), col = 0,
    width = math.max(20, pw - 2), height = height, border = "rounded", style = "minimal",
    title = opts.title, title_pos = "left", footer = opts.footer, footer_pos = "right",
  })
  vim.wo[win].wrap, vim.wo[win].linebreak = true, true
  local done = false
  local function close()
    if done then
      return
    end
    done = true
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    vim.cmd.stopinsert()
    if opts.on_close then
      opts.on_close()
    end
  end
  vim.api.nvim_create_autocmd("WinClosed", { pattern = tostring(win), once = true, callback = close })
  local function body()
    local b = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    return vim.trim(table.concat(b, "\n")) ~= "" and b or nil
  end
  local function map(modes, lhs, fn)
    vim.keymap.set(modes, lhs, function()
      local b = body()
      close()
      fn(b)
    end, { buffer = buf })
  end
  local function save(b)
    if b then
      opts.on_save(b)
    end
  end
  map({ "n", "i" }, "<C-s>", save)
  map("n", "<CR>", save)
  map("n", "q", function() end)
  map("n", "<Esc>", function() end)
  for lhs, fn in pairs(opts.keys or {}) do
    map({ "n", "i" }, lhs, fn)
  end
  -- Moving to another thread would leave this box writing to a thread the panel no longer shows.
  for _, lhs in ipairs({ "]r", "[r" }) do
    vim.keymap.set("n", lhs, function()
      vim.notify("Save (<C-s>) or cancel (q) this first")
    end, { buffer = buf })
  end
  vim.cmd.startinsert({ bang = #lines > 0 })
end

-- Thread actions ----------------------------------------------------------------------------------

-- Adds what Erik wrote to `c` in `file`: on his own unanswered comment it replaces his text, else it
-- follows up. `file` is the review the box opened on, so a save still lands if the review closed.
local function add(file, c, body)
  update_thread(file, c, function(t)
    if c.own then
      t.entries = { { who = "erik", lines = body } }
    else
      table.insert(t.entries, { who = "erik", lines = body })
    end
    t.done = false
  end)
  if c.own and R and R.file == file then
    R.key = key_of({ file = c.file, line = c.line, ["end"] = c["end"], title = c.title,
                     entries = { { who = "erik", lines = body } } })
  end
end

-- d: hands the current thread to Claude's chat to talk through; the thread gets the outcome after.
function M.discuss()
  local c = R and current()
  if not c then
    return
  end
  local lines = {
    ("Erik wants to talk through the review thread %s (in %s)."):format(label_of(c), R.file),
    "Explain it here in chat and discuss until he's satisfied. Then add a short `→` outcome to the end",
    "of that block in review.md, without ticking it.",
    "",
  }
  vim.list_extend(lines, thread_text(c))
  pick_agent(false, function(t)
    deliver(t, table.concat(lines, "\n"), ": switch to its tab to talk")
  end)
end

-- x: toggles the current thread's tick.
function M.resolve()
  local c = R and current()
  if not c then
    return
  end
  update_thread(R.file, c, function(t) t.done = not t.done end)
  render()
end

-- r: a reply to the current thread; on Erik's own unanswered comment, an edit of his text. <C-d>
-- saves what he wrote and takes the thread to Claude's chat; <C-x> saves it and resolves.
function M.reply()
  local c = R and current()
  if not c then
    return
  end
  local file = R.file
  input({
    title = c.own and " edit your comment " or " reply ",
    footer = " <C-s> save · <C-d> discuss · <C-x> resolve · q cancel ",
    lines = c.own and c.entries[1] and c.entries[1].lines or {},
    on_save = function(body)
      add(file, c, body)
      render()
    end,
    keys = {
      ["<C-d>"] = function(body)
        if body then
          add(file, c, body)
        end
        render()
        M.discuss()
      end,
      ["<C-x>"] = function(body)
        if body then
          add(file, c, body)
        end
        M.resolve()
      end,
    },
  })
end

-- Entry points ------------------------------------------------------------------------------------

-- The thread under the cursor: in the panel, the panel's thread; in code, the narrowest thread
-- covering the line, Erik's own before a stop, else the panel's thread while the panel is open.
-- Returns the review file and the thread.
local function thread_here()
  if panel_valid() and vim.api.nvim_get_current_win() == R.win then
    return R.file, current()
  end
  local file, path = review_file(0)
  if not file then
    return nil
  end
  local items, meta = parse(file)
  local root = meta.root or root_of(path)
  local l = vim.fn.line(".")
  local function covers(c)
    return stop_file(meta.roots, root, c.file) == path and c.line <= l and l <= c["end"]
  end
  -- The panel's thread wins when it covers this line, so a key never acts on a thread the panel
  -- does not show while the panel's own thread is under the cursor.
  if panel_valid() and R.file == file then
    local c = current()
    if c and covers(c) then
      return file, c
    end
  end
  local found
  for _, c in ipairs(items) do
    if covers(c) then
      local span = c["end"] - c.line
      local best = found and (found["end"] - found.line)
      if not found or span < best or (span == best and found.stop and not c.stop) then
        found = c
      end
    end
  end
  if not found and panel_valid() then
    return R.file, current()
  end
  return file, found
end

-- Space v v: a reply to the thread on this line, or to the panel's thread, from the code window.
function M.here()
  local file, c = thread_here()
  if not c then
    vim.notify("No thread on this line")
    return
  end
  local from = vim.api.nvim_get_current_win()
  ensure(file)
  if from ~= R.win then
    R.code_win = from
  end
  R.key, R.draft = key_of(c), nil
  M.reply()
end

-- Space v x: resolves or reopens the thread on this line, or the panel's thread.
function M.resolve_here()
  local file, c = thread_here()
  if not c then
    vim.notify("No thread on this line")
    return
  end
  ensure(file)
  R.key, R.draft = key_of(c), nil
  M.resolve()
end

-- Space v d: talks the thread on this line, or the panel's thread, through in Claude's chat.
function M.discuss_here()
  local file, c = thread_here()
  if not c then
    vim.notify("No thread on this line")
    return
  end
  ensure(file)
  R.key, R.draft = key_of(c), nil
  render()
  M.discuss()
end

-- Space v t: opens the review panel, or closes it when it is open.
function M.toggle()
  if panel_valid() then
    M.close()
  else
    M.open()
  end
end

-- Space v c: a new comment on lines l1-l2 of this buffer, written in the panel.
function M.comment(l1, l2)
  local file, path = review_file(0)
  if not file then
    return
  end
  local src = vim.api.nvim_get_current_buf()
  local from = vim.api.nvim_get_current_win()
  ensure(file)
  R.code_win = from
  local code = vim.api.nvim_buf_get_lines(src, l1 - 1, l2, false)
  local quote = {}
  for i = 1, math.min(#code, 6) do
    table.insert(quote, "> " .. code[i])
  end
  if #code > 6 then
    table.insert(quote, "> …")
  end
  local draft = { file = stop_path(R.roots, R.root, path), path = path, root = R.root, l1 = l1, l2 = l2, quote = quote }
  local file = R.file
  R.draft = draft
  input({
    title = " comment on " .. range_label(l1, l2) .. " ",
    footer = " <C-s> save · q cancel ",
    on_save = function(body)
      local key = write_comment(file, draft, body)
      if R and R.file == file then
        R.key, R.draft = key, nil
      end
      M.refresh(src)
      render()
    end,
    on_close = function()
      if R and R.draft then
        R.draft = nil
        vim.schedule(render)
      end
    end,
  })
end

-- Space v t: opens the review of this buffer's topic, or `file` (a review.md or its folder), at its
-- current thread (the first, for a review not yet open).
function M.open(file)
  if not file then
    local path = buf_path(0) or (vim.fn.getcwd() .. "/.")
    local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path)
    if not dir then
      return
    end
    file = dir .. "/review.md"
  end
  ensure(file)
  if #parse(R.file) == 0 then
    vim.notify("No review threads yet: ask Claude for a tour, or Space v c on a line", vim.log.levels.WARN)
    M.close()
    return
  end
  R.draft = nil
  if not R.key then
    for _, c in ipairs(parse(R.file)) do
      if c.state ~= "resolved" then
        R.key = key_of(c)
        break
      end
    end
  end
  render(true)
end

-- ]r / [r: the next or previous thread that is not resolved (Space v l lists those too). Past the
-- last one, offers to send the open ones and close.
function M.move(step)
  if not R then
    return M.open()
  end
  R.draft = nil
  local items, _, idx = threads()
  local k = (idx or (step > 0 and 0 or #items + 1)) + step
  while items[k] and items[k].state == "resolved" do
    k = k + step
  end
  if items[k] then
    R.key = key_of(items[k])
  elseif step > 0 then
    return M.finish()
  end
  render(true)
end

function M.finish()
  local open = 0
  for _, c in ipairs(parse(R.file)) do
    open = open + (c.state == "open" and 1 or 0)
  end
  local question = open > 0
      and ("Send %d open thread%s to Claude and close the review?"):format(open, open == 1 and "" or "s")
      or "No open threads. Close the review?"
  if vim.fn.confirm(question, "&Yes\n&No", 2) ~= 1 then
    return
  end
  if open > 0 then
    M.send()
  end
  M.close()
end

-- Space v q: closes the panel and puts the code window back as it was.
function M.close()
  if not R then
    return
  end
  local r = R
  R = nil
  if r.win and vim.api.nvim_win_is_valid(r.win) then
    vim.api.nvim_win_close(r.win, true)
  end
  if r.saved_wrap and r.code_win and vim.api.nvim_win_is_valid(r.code_win) then
    for k, v in pairs(r.saved_wrap[vim.api.nvim_win_get_buf(r.code_win)] or {}) do
      vim.wo[r.code_win][k] = v
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    vim.api.nvim_buf_clear_namespace(b, hl_ns, 0, -1)
  end
  for b in pairs(r.based) do
    if vim.api.nvim_buf_is_valid(b) then
      vim.api.nvim_buf_call(b, function() pcall(require("gitsigns").change_base, nil) end)
    end
  end
end

-- Space v s: tells Claude the open threads are ready. `pick` chooses the session.
function M.send(pick)
  if not R then
    local file = review_file(0)
    if not file or vim.fn.filereadable(file) == 0 then
      vim.notify("No review threads yet", vim.log.levels.WARN)
      return
    end
    ensure(file)
  end
  local file = R.file
  pick_agent(pick, function(t)
    deliver(t, ("Review comments are ready in %s: work through the open ones."):format(file))
  end)
end

-- Space v l: every thread, answered first, then open, then stops, then resolved. Enter shows it in
-- the panel.
function M.list()
  local file = R and R.file or review_file(0)
  if not file then
    return
  end
  local all = parse(file)
  local order = { answered = 1, open = 2, stop = 3, resolved = 4 }
  table.sort(all, function(a, b)
    if order[a.state] ~= order[b.state] then
      return order[a.state] < order[b.state]
    end
    return a.idx < b.idx
  end)
  local items = {}
  for _, c in ipairs(all) do
    local last = c.entries[#c.entries]
    local summary = c.state == "stop" and (c.title or "")
        or ((c.state == "answered" and "→ " or "") .. ((last and last.lines[1]) or ""))
    local label = ("%s:%s"):format(c.file, range_label(c.line, c["end"]))
    local preview = { ("## %s %s · %s"):format(STYLE[c.state].sign, c.state, label_of(c)), "" }
    vim.list_extend(preview, thread_text(c))
    table.insert(items, {
      text = label .. " " .. summary, state = c.state, label = label, summary = summary, key = key_of(c),
      preview = { text = table.concat(preview, "\n"), ft = "markdown", loc = false },
    })
  end
  if #items == 0 then
    vim.notify("No review threads yet")
    return
  end
  Snacks.picker({
    title = "Review threads",
    items = items,
    preview = "preview",
    format = function(item)
      local st = STYLE[item.state]
      return { { st.sign .. " ", st.hl }, { item.label, "SnacksPickerFile" }, { "  " }, { item.summary, st.hl } }
    end,
    confirm = function(picker, item)
      picker:close()
      if not item then
        return
      end
      -- The picker gives focus back to the old window on a scheduled callback; go after it.
      vim.schedule(function()
        vim.schedule(function()
          ensure(file)
          R.key, R.draft = item.key, nil
          render(true)
        end)
      end)
    end,
  })
end

-- Space v R: review.md itself, in a split.
function M.open_review_md()
  local file = R and R.file or review_file(0)
  if file then
    vim.cmd("split " .. vim.fn.fnameescape(file))
  end
end

-- Space v f: a file in this buffer's topic folder: plans, reports and drafts that agents wrote.
function M.topic_files()
  local path = buf_path(0) or (vim.fn.getcwd() .. "/.")
  local dir = in_work(path) and vim.fs.dirname(path) or topic_dir(path, true)
  if dir and vim.fn.isdirectory(dir) == 0 then
    vim.notify("No topic folder yet: " .. dir)
  elseif dir then
    Snacks.picker.files({ cwd = dir, title = "Topic: " .. vim.fs.basename(dir) })
  end
end

-- Space v D: this file against the review's base (or origin/main), side by side.
function M.diff()
  local file = R and buf_path(0)
  require("gitsigns").diffthis(file and base_for(file) or "origin/main", { vertical = true })
end

-- Called by `ov --review` over the worktree's socket: leaves any float, then opens the review.
function _G.OrcaReview(file)
  if vim.api.nvim_win_get_config(0).relative ~= "" then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(w).relative == "" then
        vim.api.nvim_set_current_win(w)
        break
      end
    end
  end
  M.open(file)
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
-- The keys used on every thread are lowercase; v, x and d act on the thread on this line, else on
-- the panel's thread. The rarer ones are capitals.
map("n", "<leader>vv", M.here, { desc = "Reply to the thread" })
map("n", "<leader>vx", M.resolve_here, { desc = "Resolve or reopen the thread" })
map("n", "<leader>vd", M.discuss_here, { desc = "Discuss the thread in Claude's chat" })
map("n", "]r", function() M.move(1) end, { desc = "Next review thread" })
map("n", "[r", function() M.move(-1) end, { desc = "Previous review thread" })
map("n", "<leader>vs", function() M.send() end, { desc = "Send the open threads to Claude" })
map("n", "<leader>vt", M.toggle, { desc = "Open or close the review panel" })
map("n", "<leader>vq", M.close, { desc = "Close the review panel" })
map("n", "<leader>vl", M.list, { desc = "List all review threads" })
map("n", "<leader>vS", function() M.send(true) end, { desc = "Send the open threads to a chosen Claude" })
map("n", "<leader>vD", M.diff, { desc = "Diff against base" })
map("n", "<leader>vR", M.open_review_md, { desc = "Open review.md" })
map("n", "<leader>vf", M.topic_files, { desc = "Files in the topic folder" })

vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
  group = vim.api.nvim_create_augroup("review_marks", {}),
  callback = function(ev)
    M.refresh(ev.buf)
    apply_base(ev.buf)
  end,
})
-- gitsigns attaches after BufEnter; its first update is when a new buffer can take its base.
vim.api.nvim_create_autocmd("User", {
  pattern = "GitSignsUpdate", group = "review_marks",
  callback = function(ev) apply_base(ev.data and ev.data.buffer or ev.buf) end,
})

require("which-key").add({ { "<leader>v", group = "review" } })

return M
