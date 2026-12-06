-- smrt: smrt-review's findings in Neovim. No dependencies; nvim-dap and a language server are
-- used when present. Works in any checkout of the reviewed repo: open Neovim at its root.
--
--   :Findings [N|file]   the PR's findings in the quickfix list (each finding, then ↳ its related
--                        code), and its sheet (smrt-sheet) written next to the JSONL
--   :FindingDetail       the current finding's section of the sheet, in a split
--   :FindingDiff         the finding's file against the PR's base, side by side
--   :FindingsDiff        the whole PR diff
--   :FindingBreakpoints  the finding's repro breakpoints, set in nvim-dap (or listed)
--   :FindingTest [test]  run the finding's test, or the one given ($SMRT_TEST_CMD, else the
--                        project's pytest)
--   :FindingDebug [test] the same under the debugger, stopping at the finding's breakpoints
--   :SmrtInfo            what's loaded and what's available here
--
-- "The current finding" is the quickfix entry under the cursor in the quickfix window, the
-- section the cursor is in on the sheet, or else the last entry you jumped to.
local M = {}
local S = { findings = {}, by_id = {}, runs = {} }   -- the loaded PR
local WARN, INFO = vim.log.levels.WARN, vim.log.levels.INFO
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
  local sha, findings, runs = latest and latest.sha, {}, {}
  for _, r in ipairs(recs) do
    if r.sha == sha then table.insert(r.location and findings or runs, r) end
  end
  table.sort(findings, function(a, b)
    local ka, kb = rank[a.priority] or 4, rank[b.priority] or 4
    if ka ~= kb then return ka < kb end
    if a.location.path ~= b.location.path then return a.location.path < b.location.path end
    return (a.location.range.start.line or 0) < (b.location.range.start.line or 0)
  end)
  return findings, runs, sha
end

local function at(loc) return loc.path, (loc.range and loc.range.start and loc.range.start.line) or 1 end

function M.load(arg)
  local r = root()
  local file = resolve(arg or '', r)
  if not file then
    return say('no findings file: run smrt-review, or :Findings <pr> / <path to pr-N.jsonl>', WARN)
  end
  local findings, runs, sha = load(file)
  S = { root = r, file = file, sha = sha, findings = findings, runs = runs, by_id = {},
        pr = file:match('pr%-(%d+)%.jsonl$'), sheet = file:gsub('%.jsonl$', '.md') }
  local items = {}
  for i, f in ipairs(findings) do
    S.by_id[f.id] = f
    local p, l = at(f.location)
    table.insert(items, { filename = r .. '/' .. p, lnum = l,
      end_lnum = f.location.range and f.location.range['end'] and f.location.range['end'].line or nil,
      type = (f.priority == 'critical' or f.priority == 'high') and 'E' or 'W',
      text = ('%d. [%s · %s] %s'):format(i, f.priority or '?', f.model or '?', f.message or ''),
      user_data = { id = f.id } })
    for _, rel in ipairs(f.related_locations or {}) do
      local rp, rl = at(rel.location)
      table.insert(items, { filename = r .. '/' .. rp, lnum = rl, type = 'I',
        text = '   ↳ ' .. (rel.message or ''), user_data = { id = f.id } })
    end
  end
  vim.fn.setqflist({}, ' ', { title = ('PR %s · %s · %d findings'):format(S.pr or '?',
    (sha or '?'):sub(1, 7), #findings), items = items })
  -- the sheet, regenerated each time
  local out = vim.system({ sheet_cmd, file }, { text = true }):wait()
  if out.code == 0 then vim.fn.writefile(vim.split(out.stdout, '\n'), S.sheet)
  else say('smrt-sheet failed: ' .. (out.stderr or ''), WARN) end
  -- runs that found nothing, or failed
  for _, run in ipairs(runs) do
    if run.no_findings then say(('%s: nothing found'):format(run.model))
    elseif run.error then say(('%s: error: %s'):format(run.model, run.error), WARN) end
  end
  local head = git({ 'rev-parse', 'HEAD' })
  if sha and head and head ~= sha then
    say(('this checkout is at %s, the findings are for %s. Line numbers may not match: '
      .. 'git worktree add ../pr-%s %s'):format(head:sub(1, 7), sha:sub(1, 7), S.pr or 'N', sha:sub(1, 7)), WARN)
  end
  vim.cmd('botright copen')
end

-- The finding the cursor is on: the quickfix line, the sheet section, or the last jump.
function M.current()
  local id
  if vim.bo.buftype == 'quickfix' then
    local it = vim.fn.getqflist()[vim.fn.line('.')]
    id = it and it.user_data and it.user_data.id
  elseif S.sheet and vim.api.nvim_buf_get_name(0) == S.sheet then
    local l = vim.fn.search('\\[\\[.\\{-}\\]\\]', 'bcnW')
    id = l > 0 and vim.fn.getline(l):match('%[%[(.-)%]%]') or nil
  end
  if not id then
    local q = vim.fn.getqflist({ idx = 0, items = 0 })
    local it = q.items[q.idx]
    id = it and it.user_data and it.user_data.id
  end
  local f = id and S.by_id[id]
  if not f then say('no current finding: run :Findings, then pick an entry', WARN) end
  return f
end

local function goto_finding(f)
  local p, l = at(f.location)
  if vim.bo.buftype == 'quickfix' then vim.cmd('wincmd p') end
  vim.cmd.edit(vim.fn.fnameescape(S.root .. '/' .. p))
  pcall(vim.api.nvim_win_set_cursor, 0, { l, 0 })
end

function M.detail()
  local f = M.current(); if not f then return end
  vim.cmd('botright vsplit ' .. vim.fn.fnameescape(S.sheet))
  vim.fn.search('\\V[[' .. f.id .. ']]', 'w')
  vim.cmd('normal! zt')
end

-- The PR's base commit: merge-base of the head with origin/<base>, or <base>.
local function base()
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

function M.diff()
  local f = M.current(); if not f then return end
  local b, why = base()
  if not b then return say('no base to diff against: ' .. why, WARN) end
  goto_finding(f)
  local p = (at(f.location))
  local ft = vim.bo.filetype
  local old = git({ 'show', b .. ':' .. p }) or ''
  vim.cmd('diffthis')
  vim.cmd('leftabove vnew')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(old, '\n'))
  vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile, vim.bo.modifiable = 'nofile', 'wipe', false, false
  vim.bo.filetype = ft
  pcall(vim.api.nvim_buf_set_name, 0, ('base %s:%s'):format(b:sub(1, 7), p))
  vim.cmd('diffthis | wincmd p')
end

function M.pr_diff()
  if not S.file then return say('run :Findings first', WARN) end
  vim.cmd('tabnew ' .. vim.fn.fnameescape((S.file:gsub('%.jsonl$', '.diff'))))
  vim.bo.readonly = true
end

function M.breakpoints(f)
  f = f or M.current(); if not f then return end
  local bps = (f.repro or {}).breakpoints or {}
  if #bps == 0 then return say('this finding names no breakpoints', WARN) end
  local ok, dapbp = pcall(require, 'dap.breakpoints')
  local items = {}
  for _, b in ipairs(bps) do
    local p, l = b:match('^(.-):(%d+)')
    if p then
      local file = S.root .. '/' .. p
      if ok then
        local buf = vim.fn.bufadd(file); vim.fn.bufload(buf)
        dapbp.set({}, buf, tonumber(l))
      end
      table.insert(items, { filename = file, lnum = tonumber(l), text = 'breakpoint: ' .. f.id })
    end
  end
  vim.fn.setloclist(0, {}, ' ', { title = 'breakpoints', items = items })
  say(('%d breakpoint%s %s (:lopen lists them)'):format(#items, #items == 1 and '' or 's',
    ok and 'set in nvim-dap' or 'listed; nvim-dap is not installed'))
  return ok
end

local function test_of(f, given)          -- given: a test id from the command line
  if given and given ~= '' then return given end
  local r = f.repro or {}
  if r.test then return r.test end
  say('no existing test for this finding; name one (:FindingDebug tests/x.py::test_y)'
    .. (r.test_idea and ('. Test idea: ' .. r.test_idea) or ''), WARN)
end

function M.test(given)
  local f = M.current(); if not f then return end
  local t = test_of(f, given); if not t then return end
  local cmd = vim.env.SMRT_TEST_CMD or (vim.fn.shellescape(M.python()) .. ' -m pytest')
  vim.cmd('botright 15new')
  vim.fn.jobstart(cmd .. ' ' .. vim.fn.shellescape(t), { term = true, cwd = S.root })
  vim.cmd('startinsert')
end

function M.debug(given)
  local f = M.current(); if not f then return end
  local t = test_of(f, given); if not t then return end
  local ok, dap = pcall(require, 'dap')
  if not ok then return say('nvim-dap is not installed (scripts/install.sh --nvim)', WARN) end
  M.breakpoints(f)
  dap.run({ type = 'python', request = 'launch', name = 'finding ' .. f.id, module = 'pytest',
    args = { t, '-q' }, cwd = S.root, pythonPath = M.python(), justMyCode = false })
end

function M.info()
  local lsp = vim.lsp.get_clients({ bufnr = 0 })
  local lines = {
    'findings:  ' .. (S.file or 'none loaded (:Findings)'),
    'reviewed:  ' .. (S.sha and S.sha:sub(1, 7) or '-') .. '   checkout: ' .. ((git({ 'rev-parse', '--short', 'HEAD' })) or '-'),
    'python:    ' .. M.python(),
    'tests:     ' .. (vim.env.SMRT_TEST_CMD or (M.python() .. ' -m pytest')),
    'debugger:  ' .. (pcall(require, 'dap') and 'nvim-dap' or 'not installed'),
    'language:  ' .. (#lsp > 0 and lsp[1].name or 'no server on this buffer'),
  }
  say('\n' .. table.concat(lines, '\n'))
end

function M.setup()
  local c = vim.api.nvim_create_user_command
  c('Findings', function(o) M.load(o.args) end, { nargs = '?', complete = 'file' })
  c('FindingDetail', M.detail, {})
  c('FindingDiff', M.diff, {})
  c('FindingsDiff', M.pr_diff, {})
  c('FindingBreakpoints', function() M.breakpoints() end, {})
  c('FindingTest', function(o) M.test(o.args) end, { nargs = '?' })
  c('FindingDebug', function(o) M.debug(o.args) end, { nargs = '?' })
  c('SmrtInfo', M.info, {})
end

M._state = function() return S end   -- for tests
return M
