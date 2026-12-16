-- smrt.ui: the review layout, from off-the-shelf plugins (pinned in scripts/nvim.lock). Each is
-- optional: a missing one is skipped. Plain Unicode icons, so no Nerd Font is needed.
--
--   ┌ files ──────┬ code ─────────────────────┬ findings (Trouble) ──┐
--   │ neo-tree,   │ ▲ the finding's line,     ├ detail (the sheet) ──┤
--   │ PR's files  │   its text beside it      ├ variables, stack ────┤  (while debugging)
--   │ marked      │ ⏺ breakpoints             │ (nvim-dap-ui)        │
--   ├ tests ──────┴───────────────────────────┴──────────────────────┤
--   │ test output (neotest) · debug console and REPL (nvim-dap-ui)   │
--   └────────────────────────────────────────────────────────────────┘
--
-- edgy.nvim keeps each panel at its edge; diffview.nvim does diffs in their own tab.
local M = {}
local smrt = require('smrt')
local function has(m) local ok, mod = pcall(require, m); return ok and mod or nil end

local function trouble_setup(trouble)
  trouble.setup({
    focus = false, warn_no_results = false, open_no_results = true, auto_preview = false,
    icons = {
      indent = { top = '│ ', middle = '├╴', last = '└╴', fold_open = '▾ ', fold_closed = '▸ ', ws = '  ' },
      folder_closed = '▸ ', folder_open = '▾ ', kinds = {},
    },
    formatters = {    -- a finding's or related line's place, coloured by priority
      smrt_at = function(ctx)
        local d = ctx.item.item
        local name = vim.diagnostic.severity[d.severity] or 'HINT'
        return { text = d.user_data and d.user_data.at or '', hl = 'Diagnostic' .. name:sub(1, 1) .. name:sub(2):lower() }
      end,
    },
    modes = {
      -- One group per finding, most severe first: "#1 high · ⏺ 2 · test idea · model · path:line",
      -- then the finding's own line and the related lines (↳) it leads to.
      findings = {
        desc = 'smrt-review findings', mode = 'diagnostics',
        filter = { ['item.source'] = 'smrt' },
        groups = { { 'item.user_data.group', format = '{item.user_data.group}' } },
        sort = { 'item.user_data.n', 'item.user_data.order' },
        format = '{smrt_at} {message:md}',
        win = { type = 'split', position = 'right' },
        -- ]f and [f step from the last step, like :cnext. Following the cursor would put the list on
        -- the last item at the cursor's line, and items share lines (a finding's line is often
        -- another's related line), so stepping would skip ahead or get stuck.
        follow = false,
      },
    },
  })
end

local function neotree_setup(nt)
  nt.setup({
    close_if_last_window = false, popup_border_style = 'single',
    default_component_configs = {
      indent = { expander_collapsed = '▸', expander_expanded = '▾', with_markers = false },
      icon = { folder_closed = '▸', folder_open = '▾', folder_empty = '▹', folder_empty_open = '▿', default = ' ' },
      modified = { symbol = '+' },
      git_status = { symbols = { added = '+', deleted = '-', modified = '~', renamed = '→',
        untracked = '?', ignored = '·', unstaged = '', staged = '', conflict = '!' } },
      diagnostics = { symbols = { error = '▲', warn = '▲', info = '△', hint = '↳' } },
    },
    filesystem = { follow_current_file = { enabled = true }, filtered_items = { hide_dotfiles = false } },
    window = { width = 32 },
  })
end

local function dapui_setup(dapui, dap)
  dapui.setup({
    icons = { expanded = '▾', collapsed = '▸', current_frame = '▶' },
    controls = { enabled = false },
    layouts = {
      { position = 'right', size = 0.35, elements = { { id = 'scopes', size = 0.6 }, { id = 'stacks', size = 0.4 } } },
      { position = 'bottom', size = 12, elements = { 'repl' } },
    },
  })
  dap.listeners.after.event_initialized.smrt = function() dapui.open() end
  dap.listeners.before.event_terminated.smrt = function() dapui.close() end
  dap.listeners.before.event_exited.smrt = function() dapui.close() end
  vim.fn.sign_define('DapBreakpoint', { text = '⏺', texthl = 'DiagnosticError' })
  vim.fn.sign_define('DapBreakpointCondition', { text = '◆', texthl = 'DiagnosticError' })
  vim.fn.sign_define('DapStopped', { text = '▶', texthl = 'DiagnosticWarn', linehl = 'Visual' })
end

local function neotest_setup(neotest)
  local adapters = {}
  local py = has('neotest-python')
  if py then
    table.insert(adapters, py({ runner = 'pytest', python = smrt.python, dap = { justMyCode = false } }))
  end
  neotest.setup({
    adapters = adapters,
    icons = { passed = '✓', failed = '✗', running = '●', skipped = '–', unknown = '?', watching = 'w',
      test = '·', notify = '!', dir = '▸', file = '·', namespace = '◇', expanded = '╮', collapsed = '─',
      non_collapsible = '─', running_animated = { '/', '|', '\\', '-' } },
    output = { open_on_run = false },
    output_panel = { open = 'botright split | resize 12' },
    summary = { open = 'topleft vsplit | vertical resize 32' },
    quickfix = { enabled = false },
    consumers = {
      smrt = function(client)
        client.listeners.results = function(_, results)
          for id, r in pairs(results) do smrt.on_result(id, r) end
        end
        return {}
      end,
    },
  })
end

local function edgy_setup(edgy)
  local function sheet(buf) return vim.api.nvim_buf_get_name(buf):match('/pr%-%d+%.md$') ~= nil end
  edgy.setup({
    animate = { enabled = false },
    icons = { closed = '▸ ', open = '▾ ' },
    options = { left = { size = 32 }, right = { size = 0.35 }, bottom = { size = 12 } },
    wo = { winbar = true, winfixwidth = true, winfixheight = false, signcolumn = 'no', spell = false },
    left = {
      { title = 'Files', ft = 'neo-tree', size = { height = 0.6 },
        filter = function(buf) return vim.b[buf].neo_tree_source == 'filesystem' end },
      { title = 'Tests', ft = 'neotest-summary' },
    },
    right = {
      { title = 'Findings', ft = 'trouble', size = { height = 0.3 } },
      { title = 'Detail', ft = 'markdown', filter = sheet, size = { height = 0.4 } },
      { title = 'Variables', ft = 'dapui_scopes' },
      { title = 'Call stack', ft = 'dapui_stacks' },
    },
    bottom = {
      { title = 'Test output', ft = 'neotest-output-panel' },
      { title = 'REPL', ft = 'dap-repl' },
      { title = 'List', ft = 'qf' },
    },
  })
end

local function diffview_setup(dv)
  dv.setup({ use_icons = false, enhanced_diff_hl = true,
    icons = { folder_closed = '▸', folder_open = '▾' },
    signs = { fold_closed = '▸', fold_open = '▾', done = '✓' } })
end

-- The layout for a loaded PR: files on the left (the PR's changes marked against its base),
-- findings and their detail on the right.
function M.open()
  local main = vim.api.nvim_get_current_win()
  local b = smrt.base()
  if has('neo-tree') then
    require('neo-tree.command').execute({ source = 'filesystem', position = 'left', action = 'show',
      git_base = b or 'HEAD' })
  end
  if has('trouble') then require('trouble').open({ mode = 'findings', focus = false }) end
  if vim.api.nvim_win_is_valid(main) then vim.api.nvim_set_current_win(main) end
  local f = smrt._state().findings[1]
  if f then
    smrt.jump(f)
    smrt.detail(f)
    vim.defer_fn(function()
      smrt.detail(f)                                   -- again once edgy has placed and sized it
      -- the list on the finding you're at, so the first ]f goes on to the next item
      if has('trouble') then pcall(require('trouble').first, { mode = 'findings', jump = false }) end
    end, 100)
  end
end

function M.setup()
  vim.o.laststatus, vim.o.splitkeep = 3, 'screen'     -- what edgy.nvim needs
  local t = has('trouble'); if t then trouble_setup(t) end
  local nt = has('neo-tree'); if nt then neotree_setup(nt) end
  local dap, dapui = has('dap'), has('dapui'); if dap and dapui then dapui_setup(dapui, dap) end
  local n = has('neotest'); if n then neotest_setup(n) end
  local dv = has('diffview'); if dv then diffview_setup(dv) end
  local e = has('edgy'); if e then edgy_setup(e) end
  -- nested: the layout's windows must fire their own events (filetype, edgy placing them)
  vim.api.nvim_create_autocmd('User', { pattern = 'SmrtFindings', nested = true, callback = function() M.open() end })

  local k = vim.keymap.set
  local function step(dir)        -- then tell smrt which finding: the line may hold several
    return function()
      if t and t.is_open('findings') then
        t[dir]({ mode = 'findings', jump = true })
        vim.schedule(function()   -- Trouble moves in a scheduled callback too; read it after
          for _, v in ipairs(require('trouble.view').get({ open = true, mode = 'findings' })) do
            local at = v.view:at(); local d = at and at.item and at.item.item
            if d and d.user_data then smrt.select(d.user_data.smrt_id) end
          end
        end)
      else
        vim.cmd(dir == 'next' and 'silent! cnext' or 'silent! cprev')
        local it = vim.fn.getqflist()[vim.fn.getqflist({ idx = 0 }).idx]
        if it and it.user_data then smrt.select(it.user_data.id) end
      end
    end
  end
  k('n', ']f', step('next'), { desc = 'next finding or related line' })
  k('n', '[f', step('prev'), { desc = 'previous finding or related line' })
  k('n', '<leader>fl', function() if t then t.toggle({ mode = 'findings', focus = true }) else vim.cmd('copen') end end,
    { desc = 'findings: list' })
  k('n', '<leader>fd', function() smrt.detail() end, { desc = 'findings: detail' })
  k('n', '<leader>fD', smrt.diff, { desc = 'findings: diff the file against the base' })
  k('n', '<leader>fP', smrt.pr_diff, { desc = 'findings: diff the whole PR' })
  k('n', '<leader>fb', function() smrt.breakpoints() end, { desc = 'findings: set its breakpoints' })
  k('n', '<leader>ft', function() smrt.test() end, { desc = 'findings: run its test' })
  k('n', '<leader>fT', function() smrt.debug() end, { desc = 'findings: debug its test' })
  k('n', '<leader>fi', smrt.info, { desc = 'findings: info' })
  k('n', '<leader>e', '<cmd>Neotree toggle left<cr>', { desc = 'files' })
  if n then
    k('n', '<leader>tt', function() n.run.run() end, { desc = 'tests: run the nearest' })
    k('n', '<leader>tf', function() n.run.run(vim.fn.expand('%:p')) end, { desc = 'tests: run the file' })
    k('n', '<leader>td', function() n.run.run({ strategy = 'dap' }) end, { desc = 'tests: debug the nearest' })
    k('n', '<leader>ts', function() n.summary.toggle() end, { desc = 'tests: list' })
    k('n', '<leader>to', function() n.output_panel.toggle() end, { desc = 'tests: output' })
  end
  if dapui then k('n', '<leader>du', dapui.toggle, { desc = 'debug: panels' }) end
  k('n', '<leader>fq', '<cmd>DiffviewClose<cr>', { desc = 'findings: close the diff' })

  local wk = has('which-key')
  if wk then
    wk.setup({ delay = 300, icons = { mappings = false, rules = false, keys = {
      Up = '↑ ', Down = '↓ ', Left = '← ', Right = '→ ', C = 'C-', M = 'M-', D = 'D-', S = 'S-',
      CR = '⏎ ', Esc = 'Esc ', ScrollWheelDown = '', ScrollWheelUp = '', NL = '⏎ ', BS = '⌫ ',
      Space = 'Space ', Tab = 'Tab ', F1 = 'F1', F2 = 'F2', F3 = 'F3', F4 = 'F4', F5 = 'F5', F6 = 'F6',
      F7 = 'F7', F8 = 'F8', F9 = 'F9', F10 = 'F10', F11 = 'F11', F12 = 'F12' } } })
    wk.add({ { '<leader>f', group = 'findings' }, { '<leader>d', group = 'debug' },
             { '<leader>t', group = 'tests' } })
  end
end

return M
