-- smrt: smrt-review's findings in Neovim. Works in any checkout of the reviewed repo: open Neovim
-- at its root. The findings become diagnostics (namespace "smrt"), so everything that shows
-- diagnostics shows them: signs and text beside the code, the file tree, and Trouble's panel
-- (smrt.ui). Tests and debugging go through neotest, diffs through diffview, when installed.
--
--   :Findings [N|file]   load the PR's findings, write its sheet (smrt-sheet), open the layout
--   :FindingDetail       the current finding's section of the sheet
--   :FindingDiff         the finding's file against the PR's base
--   :FindingsDiff        the whole PR against its base
--   :FindingBreakpoints  set the finding's repro breakpoints in nvim-dap
--   :FindingTest [test]  run the finding's test, or the one given (path::name)
--   :FindingDebug [test] the same under the debugger, stopping at the finding's breakpoints
--   :SmrtInfo            what's loaded and what's available here
--
-- "The current finding" is the one under the cursor: in the findings panel, the sheet, or the
-- code (a finding's line or one of its related lines); else the last one you were on.
local M = {}
local S = { findings = {}, by_id = {}, runs = {}, tests = {} }   -- the loaded PR
local WARN, INFO = vim.log.levels.WARN, vim.log.levels.INFO
local sev = vim.diagnostic.severity
M.ns = vim.api.nvim_create_namespace('smrt')
local function say(msg, level) vim.notify('smrt: ' .. msg, level or INFO) end

-- smrt-sheet: on the PATH, or in <repo>/bin, this file being <repo>/nvim/lua/smrt/init.lua
-- (the config folder is usually a link to <repo>/nvim, so resolve it)
local here = vim.fn.resolve(debug.getinfo(1, 'S').source:sub(2))
local sheet_cmd = vim.fn.exepath('smrt-sheet')
if sheet_cmd == '' then sheet_cmd = vim.fn.fnamemodify(here, ':p:h:h:h:h') .. '/bin/smrt-sheet' end

local function git(args, cwd)
  local r = vim.system(vim.list_extend({ 'git', '-C', cwd or S.root or vim.fn.getcwd() }, args),
    { text = true }):wait()
  return r.code == 0 and vim.trim(r.stdout) or nil
end
local function root() return git({ 'rev-parse', '--show-toplevel' }, vim.fn.getcwd()) or vim.fn.getcwd() end

-- The project's Python: $SMRT_PYTHON, a pixi or venv environment in the repo, else python3.
function M.python()
  local r = S.root or root()
  if vim.env.SMRT_PYTHON then return vim.env.SMRT_PYTHON end
  for _, p in ipairs({ '.pixi/envs/default/bin/python', '.venv/bin/python', 'venv/bin/python' }) do
    if vim.fn.executable(r .. '/' .. p) == 1 then return r .. '/' .. p end
  end
  return vim.fn.exepath('python3')
end

local function resolve(arg, r)
  if arg ~= '' and vim.fn.filereadable(arg) == 1 then return vim.fn.fnamemodify(arg, ':p') end
  local dirs = { r .. '/smrt-design/reviews' }
  if vim.env.SMRT_REVIEWS then table.insert(dirs, 1, vim.env.SMRT_REVIEWS) end
  local found = {}
  for _, d in ipairs(dirs) do
    vim.list_extend(found, vim.fn.glob(d .. '/pr-' .. (arg ~= '' and arg or '*') .. '.jsonl', false, true))
  end
  table.sort(found, function(a, b) return vim.fn.getftime(a) > vim.fn.getftime(b) end)
  return found[1]
end

local rank = { critical = 0, high = 1, medium = 2, low = 3 }
local function load(file)            -- the most recently reviewed head's records, sorted like smrt-sheet
  local recs, latest = {}, nil
  for line in io.lines(file) do
    local ok, r = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
    if ok and type(r) == 'table' then
      table.insert(recs, r)
      if r.sha and (not latest or (r.run_at or '') > (latest.run_at or '')) then latest = r end
    end
  end
  -- at that head, each run's latest attempt only (a failed run that was retried is history)
  local sha, findings, runs, last = latest and latest.sha, {}, {}, {}
  for _, r in ipairs(recs) do
    if r.sha == sha and r.run and (r.run_at or '') > (last[r.run] or '') then last[r.run] = r.run_at or '' end
  end
  for _, r in ipairs(recs) do
    if r.sha == sha and (r.run_at or '') == (last[r.run] or '') then table.insert(r.location and findings or runs, r) end
  end
  table.sort(findings, function(a, b)
    local ka, kb = rank[a.priority] or 4, rank[b.priority] or 4
    if ka ~= kb then return ka < kb end
    if a.location.path ~= b.location.path then return a.location.path < b.location.path end
    return (a.location.range.start.line or 0) < (b.location.range.start.line or 0)
  end)
  return findings, runs, sha
end

local function at(loc)
  local r = loc.range or {}
  local l = (r.start and r.start.line) or 1
  return loc.path, l, (r['end'] and r['end'].line) or l
end

-- What a finding has, at a glance: "#1 high · request.py:299 · ⏺ 2 · test idea · model". After
-- a test run, "test ✗" (failed: the finding is reproduced), "test ✓", or "test !" (it didn't run).
local mark = { failed = ' ✗', passed = ' ✓', skipped = ' –', error = ' !' }
function M.tags(f)
  local p, l = at(f.location)
  local r, t = f.repro or {}, { ('#%d %s'):format(f.n, f.priority or '?'), ('%s:%d'):format(vim.fs.basename(p), l) }
  local bps = #(r.breakpoints or {})
  if bps > 0 then table.insert(t, '⏺ ' .. bps) end
  if r.test or f.result then table.insert(t, 'test' .. (mark[f.result] or ''))
  elseif r.test_idea then table.insert(t, 'test idea') end
  table.insert(t, ((f.model or '?'):gsub('^.*/', '')))
  return table.concat(t, ' · ')
end

local level = { critical = sev.ERROR, high = sev.ERROR, medium = sev.WARN, low = sev.INFO }
local function short(s, n)
  s = vim.trim((s or ''):gsub('%s+', ' '))
  return #s > n and (s:sub(1, n - 1) .. '…') or s
end

-- A repo file in a buffer, loaded. If another Neovim has it open (it has a swap file), the file
-- is loaded read-only, without the swap prompt: from Lua, bufload() raises the prompt as an error
-- (E325), which stopped :Findings halfway, and SwapExists doesn't fire for it. With the first swap
-- name taken, this buffer gets the next one (.swo), which is how we tell.
local function load_buf(path)
  local buf = vim.fn.bufadd(S.root .. '/' .. path)
  if vim.api.nvim_buf_is_loaded(buf) then return buf end
  local sm = vim.o.shortmess
  vim.opt.shortmess:append('A')                       -- no ATTENTION prompt for a swap file
  local ok, err = pcall(vim.fn.bufload, buf)
  vim.o.shortmess = sm
  if not ok then say(('couldn\'t load %s: %s'):format(path, err), WARN) end
  local sw = vim.fn.swapname(buf)
  if sw ~= '' and not sw:match('%.swp$') then
    vim.bo[buf].readonly = true
    say(('%s has a swap file (open in another Neovim, or left by a crash); opened read-only here'):format(path), WARN)
  end
  return buf
end

-- The findings, as diagnostics on their files: each finding at its line, each related line as a
-- hint pointing back to it.
local function render()
  vim.diagnostic.reset(M.ns)
  local by_buf = {}
  local function add(path, d)
    local buf = load_buf(path)
    by_buf[buf] = by_buf[buf] or {}
    table.insert(by_buf[buf], d)
  end
  for _, f in ipairs(S.findings) do
    local p, l, e = at(f.location)
    local group = M.tags(f)
    add(p, { lnum = l - 1, end_lnum = e - 1, col = 0, severity = level[f.priority] or sev.HINT,
      source = 'smrt', message = f.message or '',
      user_data = { smrt_id = f.id, kind = 'finding', n = f.n, order = 0, group = group,
        at = ('%s:%d'):format(vim.fs.basename(p), l), short = ('#%d %s: %s'):format(f.n, f.priority or '?', short(f.message, 70)) } })
    for i, rel in ipairs(f.related_locations or {}) do
      local rp, rl = at(rel.location)
      add(rp, { lnum = rl - 1, col = 0, severity = sev.HINT, source = 'smrt', message = rel.message or '',
        user_data = { smrt_id = f.id, kind = 'related', n = f.n, order = i, group = group,
          at = ('↳ %s:%d'):format(vim.fs.basename(rp), rl), short = ('↳ #%d %s'):format(f.n, short(rel.message, 60)) } })
    end
  end
  for buf, ds in pairs(by_buf) do vim.diagnostic.set(M.ns, buf, ds) end
end
M.render = render

-- A test's result (from neotest): marks the finding it was run for. neotest calls a run that
-- never got to the test "failed" too (no pytest, a broken import, a crashed adapter), which would
-- read as the finding reproduced. A real failure comes with pytest's report for that test
-- (result.short); without one, it's an error: the test didn't run.
function M.on_result(pos_id, result)
  local id = S.tests[pos_id]
  local f = id and S.by_id[id]
  if not f then return end
  local status = result.status
  if status == 'failed' and (result.short or '') == '' then status = 'error' end
  if f.result == status then return end
  f.result = status
  if status == 'error' then
    say(('#%d: the test didn\'t run, so it says nothing about the finding; see the test output'):format(f.n), WARN)
  end
  vim.schedule(render)
end

function M.load(arg)
  local r = root()
  local file = resolve(arg or '', r)
  if not file then
    return say('no findings file: run smrt-review, or :Findings <pr> / <path to pr-N.jsonl>', WARN)
  end
  local findings, runs, sha = load(file)
  S = { root = r, file = file, sha = sha, findings = findings, runs = runs, by_id = {}, tests = {},
        pr = file:match('pr%-(%d+)%.jsonl$'), sheet = (file:gsub('%.jsonl$', '.md')) }
  local items = {}
  for i, f in ipairs(findings) do
    f.n = i
    S.by_id[f.id] = f
    local p, l = at(f.location)
    table.insert(items, { filename = r .. '/' .. p, lnum = l, type = 'E',
      text = M.tags(f) .. ': ' .. (f.message or ''), user_data = { id = f.id } })
    for _, rel in ipairs(f.related_locations or {}) do
      local rp, rl = at(rel.location)
      table.insert(items, { filename = r .. '/' .. rp, lnum = rl, type = 'I',
        text = ('   ↳ #%d %s'):format(i, rel.message or ''), user_data = { id = f.id } })
    end
  end
  -- the quickfix list too: ]q/[q work without any plugin
  vim.fn.setqflist({}, ' ', { title = ('PR %s · %s · %d findings'):format(S.pr or '?',
    (sha or '?'):sub(1, 7), #findings), items = items })
  render()
  -- the sheet, regenerated each time
  local out = vim.system({ sheet_cmd, file }, { text = true }):wait()
  if out.code == 0 then vim.fn.writefile(vim.split(out.stdout, '\n'), S.sheet)
  else say('smrt-sheet failed: ' .. (out.stderr or ''), WARN) end
  -- one line (more would stop at "Press ENTER"); :SmrtInfo has the rest
  local clean, errors = 0, 0
  for _, run in ipairs(runs) do
    if run.no_findings then clean = clean + 1 elseif run.error then errors = errors + 1 end
  end
  local msg = ('PR %s: %d finding%s'):format(S.pr or '?', #findings, #findings == 1 and '' or 's')
  if clean > 0 then msg = msg .. (' · %d run%s found nothing'):format(clean, clean == 1 and '' or 's') end
  if errors > 0 then msg = msg .. (' · %d failed'):format(errors) end
  local head = git({ 'rev-parse', 'HEAD' })
  S.stale = sha and head and head ~= sha and head or nil
  if S.stale then msg = msg .. (' · this checkout isn\'t the reviewed commit %s (:SmrtInfo)'):format(sha:sub(1, 7)) end
  say(short(msg, vim.o.columns - 12), S.stale and WARN or INFO)
  vim.api.nvim_exec_autocmds('User', { pattern = 'SmrtFindings' })
end

local function sheet_id()             -- the finding whose section of the sheet the cursor is in
  local l = vim.fn.search('\\[\\[.\\{-}\\]\\]', 'bcnW')
  return l > 0 and vim.fn.getline(l):match('%[%[(.-)%]%]') or nil
end

-- The finding the cursor is on. quiet: don't complain if there's none.
function M.current(quiet)
  local id
  if vim.bo.filetype == 'trouble' then
    local ok, View = pcall(require, 'trouble.view')
    for _, v in ipairs(ok and View.get({ open = true }) or {}) do
      if v.view.win.win == vim.api.nvim_get_current_win() then
        local it = v.view:at().item
        id = it and it.item and it.item.user_data and it.item.user_data.smrt_id
      end
    end
  elseif vim.bo.buftype == 'quickfix' then
    local it = vim.fn.getqflist()[vim.fn.line('.')]
    id = it and it.user_data and it.user_data.id
  elseif S.sheet and vim.api.nvim_buf_get_name(0) == S.sheet then
    id = sheet_id()
  else
    -- A line can belong to several findings (one's line, another's related line). Then: the one
    -- you were on (]f and [f set it), else the finding whose own line it is.
    local here, own = {}, nil
    for _, d in ipairs(vim.diagnostic.get(0, { namespace = M.ns, lnum = vim.fn.line('.') - 1 })) do
      here[d.user_data.smrt_id] = true
      if d.user_data.kind == 'finding' then own = own or d.user_data.smrt_id end
      id = id or d.user_data.smrt_id
    end
    if S.last and here[S.last] then id = S.last else id = own or id end
  end
  if id and S.by_id[id] then S.last = id elseif quiet then return nil end
  local f = S.by_id[S.last or '']
  if not f and not quiet then say('no current finding: run :Findings, then pick one', WARN) end
  return f
end

-- Opens a finding's line in the current window.
function M.jump(f)
  local p, l = at(f.location)
  vim.cmd.edit(vim.fn.fnameescape(S.root .. '/' .. p))
  pcall(vim.api.nvim_win_set_cursor, 0, { l, 0 })
  vim.cmd('normal! zz')
  S.last = f.id
end

local function sheet_win()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if S.sheet and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == S.sheet then return w end
  end
end

local function scroll_sheet(w, f)
  S.shown = f.id
  vim.api.nvim_win_call(w, function()
    vim.fn.cursor(1, 1)
    if vim.fn.search('\\V[[' .. f.id .. ']]', 'cW') > 0 then vim.cmd('normal! zt') end
  end)
end

-- The detail: the sheet, open beside the findings, at the current finding.
function M.detail(f)
  f = f or M.current(); if not f then return end
  local w = sheet_win()
  if not w then
    local from = vim.api.nvim_get_current_win()
    vim.cmd('botright vsplit ' .. vim.fn.fnameescape(S.sheet))
    vim.bo.modifiable, vim.bo.readonly = false, true
    vim.wo.number, vim.wo.wrap = false, true
    w = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_is_valid(from) then vim.api.nvim_set_current_win(from) end
  end
  scroll_sheet(w, f)
end

-- Keeps the detail on the finding under the cursor, if the detail is open.
function M.follow()
  if not S.sheet or (S.sheet and vim.api.nvim_buf_get_name(0) == S.sheet) then return end
  local w = sheet_win(); if not w then return end
  local f = M.current(true)
  if f and f.id ~= S.shown then scroll_sheet(w, f) end
end

-- Makes a finding the current one and shows it in the detail: for ]f and [f, which know which
-- finding they stepped to even where a line has several.
function M.select(id)
  local f = S.by_id[id]; if not f then return end
  S.last = id
  local w = sheet_win()
  if w and S.shown ~= id then scroll_sheet(w, f) end
end

-- Keeps the detail on its finding when the layout changes. A panel opening (neotest's output,
-- the debugger's) resizes the windows, and the resize can scroll the sheet to the end of the
-- finding's section, so the next finding's heading is what you see. If the finding's own
-- heading has gone out of view, put it back at the top; if you've scrolled and it still shows,
-- leave it.
function M.keep_detail()
  local w = sheet_win(); local f = w and S.by_id[S.shown or '']
  if not f then return end
  local info = vim.fn.getwininfo(w)[1]
  local head = vim.api.nvim_win_call(w, function() return vim.fn.search('\\V[[' .. f.id .. ']]', 'nw') end)
  if head == 0 or head < info.topline or head > info.botline then scroll_sheet(w, f) end
end

-- The PR's base commit: merge-base of the head with origin/<base>, or <base>.
function M.base()
  local pj = S.file and S.file:gsub('%.jsonl$', '.pr.json')
  local ok, pr = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(pj), '\n')) end)
  local b = ok and pr and pr.baseRefName
  if not b then return nil, 'no ' .. vim.fn.fnamemodify(pj or '', ':t') end
  for _, ref in ipairs({ 'origin/' .. b, b }) do
    local mb = git({ 'merge-base', S.sha, ref })
    if mb then return mb, ref end
  end
  return nil, ('neither origin/%s nor %s is here: git fetch origin %s'):format(b, b, b)
end

local function diffview(args)
  local b, why = M.base()
  if not b then return say('no base to diff against: ' .. why, WARN) end
  if vim.fn.exists(':DiffviewOpen') ~= 2 then return say('diffview.nvim is not installed', WARN) end
  vim.cmd('DiffviewOpen ' .. b .. (args or ''))
end
function M.diff()
  local f = M.current(); if not f then return end
  diffview(' -- ' .. vim.fn.fnameescape((at(f.location))))
end
function M.pr_diff()
  if not S.file then return say('run :Findings first', WARN) end
  diffview()
end

function M.breakpoints(f)
  f = f or M.current(); if not f then return end
  local bps = (f.repro or {}).breakpoints or {}
  if #bps == 0 then return say('this finding names no breakpoints', WARN) end
  local ok, dapbp = pcall(require, 'dap.breakpoints')
  if not ok then return say('nvim-dap is not installed', WARN) end
  local n = 0
  for _, b in ipairs(bps) do
    local p, l = b:match('^(.-):(%d+)')
    if p then
      local buf = load_buf(p)
      dapbp.set({}, buf, tonumber(l)); n = n + 1
    end
  end
  say(('%d breakpoint%s set (⏺ in the margin)'):format(n, n == 1 and '' or 's'))
  return true
end

local function test_of(f, given)          -- given: a test id from the command line
  if given and given ~= '' then return given end
  local r = f.repro or {}
  if r.test then return r.test end
  say('no existing test for this finding; name one (:FindingDebug tests/x.py::test_y)'
    .. (r.test_idea and ('. Test idea: ' .. r.test_idea) or ''), WARN)
end

-- Runs the finding's test with neotest (strategy 'dap': under the debugger), which marks it
-- passed or failed beside the test and in its panel; the finding's tags show the result too.
function M.test(given, strategy)
  local f = M.current(); if not f then return end
  local t = test_of(f, given); if not t then return end
  if strategy == 'dap' and not M.breakpoints(f) and not pcall(require, 'dap') then return end
  local ok, neotest = pcall(require, 'neotest')
  if not ok then return say('neotest is not installed', WARN) end
  local file, rest = t:match('^([^:]+)(.*)$')
  local id = vim.fs.normalize(S.root .. '/' .. file) .. rest
  S.tests[id] = f.id
  neotest.run.run({ id, strategy = strategy })
  if strategy ~= 'dap' then neotest.output_panel.open() end
end
function M.debug(given) M.test(given, 'dap') end

function M.info()
  local lsp = vim.lsp.get_clients({ bufnr = 0 })
  local lines = {
    'findings:  ' .. (S.file or 'none loaded (:Findings)'),
    'reviewed:  ' .. (S.sha and S.sha:sub(1, 7) or '-') .. '   checkout: ' .. ((git({ 'rev-parse', '--short', 'HEAD' })) or '-'),
    'python:    ' .. M.python(),
    'tests:     ' .. (pcall(require, 'neotest') and 'neotest (pytest)' or 'neotest not installed'),
    'debugger:  ' .. (pcall(require, 'dap') and 'nvim-dap' or 'not installed'),
    'language:  ' .. (#lsp > 0 and lsp[1].name or 'no server on this buffer'),
  }
  for _, run in ipairs(S.runs or {}) do
    if run.no_findings then table.insert(lines, ('run:       %s · %s: nothing found'):format(run.model, run.lens))
    elseif run.error then table.insert(lines, ('run:       %s · %s: failed: %s'):format(run.model, run.lens, short(run.error, 100))) end
  end
  if S.stale then
    table.insert(lines, ('line numbers may not match: the findings are for %s. To review that commit: '
      .. 'git worktree add ../pr-%s %s'):format(S.sha:sub(1, 7), S.pr or 'N', S.sha:sub(1, 7)))
  end
  say('\n' .. table.concat(lines, '\n'))
end

function M.setup()
  local c = vim.api.nvim_create_user_command
  c('Findings', function(o) M.load(o.args) end, { nargs = '?', complete = 'file' })
  c('FindingDetail', function() M.detail() end, {})
  c('FindingDiff', M.diff, {})
  c('FindingsDiff', M.pr_diff, {})
  c('FindingBreakpoints', function() M.breakpoints() end, {})
  c('FindingTest', function(o) M.test(o.args) end, { nargs = '?' })
  c('FindingDebug', function(o) M.debug(o.args) end, { nargs = '?' })
  c('SmrtInfo', M.info, {})
  local group = vim.api.nvim_create_augroup('smrt', {})
  vim.api.nvim_create_autocmd({ 'CursorMoved' }, { group = group,
    callback = function() if S.sheet then M.follow() end end })
  vim.api.nvim_create_autocmd({ 'WinResized' }, { group = group,   -- after edgy has placed things
    callback = function() if S.sheet then vim.schedule(M.keep_detail) end end })
  vim.diagnostic.config({
    virtual_text = { spacing = 4, prefix = '', format = function(d) return d.user_data.short end },
    signs = { text = { [sev.ERROR] = '▲', [sev.WARN] = '▲', [sev.INFO] = '△', [sev.HINT] = '↳' } },
    underline = false, severity_sort = true,
  }, M.ns)
end

M._state = function() return S end   -- for tests
return M
