-- smrt-nvim: a small Neovim setup for reviewing smrt-review's findings. Started by the smrt-nvim
-- command (scripts/install.sh --nvim) with its own config and data folders, so it never touches
-- your own Neovim. Space is the leader. :SmrtKeys lists the keys below.
local home = vim.env.SMRT_NVIM_HOME or (vim.fn.stdpath('data') .. '-tools')
vim.g.mapleader = ' '
vim.o.number, vim.o.relativenumber, vim.o.signcolumn = true, false, 'yes'
vim.o.mouse, vim.o.clipboard = 'a', 'unnamedplus'
vim.o.splitright, vim.o.splitbelow = true, true
vim.o.ignorecase, vim.o.smartcase = true, true
vim.o.wrap, vim.o.linebreak = false, true
vim.o.diffopt = 'internal,filler,closeoff,vertical,algorithm:histogram,linematch:60'
vim.api.nvim_create_autocmd('FileType', { pattern = { 'markdown', 'qf' },
  callback = function() vim.wo.wrap = true end })

local smrt = require('smrt')
smrt.setup()

-- Python: basedpyright for go-to-definition, references and hover, against the project's own
-- environment (smrt.python()), so jumps reach into its dependencies too. Type errors are off:
-- this is for reading code, not linting it.
local pyright = home .. '/bin/basedpyright-langserver'
if vim.fn.executable(pyright) == 1 then
  vim.lsp.config('basedpyright', {
    cmd = { pyright, '--stdio' },
    filetypes = { 'python' },
    root_markers = { 'pyproject.toml', 'pixi.toml', 'setup.py', 'setup.cfg', 'requirements.txt', '.git' },
    settings = {
      python = { pythonPath = smrt.python() },
      basedpyright = { analysis = { typeCheckingMode = 'off', diagnosticMode = 'openFilesOnly' } },
    },
  })
  vim.lsp.enable('basedpyright')
end
vim.api.nvim_create_autocmd('LspAttach', { callback = function(ev)
  local o = { buffer = ev.buf }
  vim.keymap.set('n', 'gd', vim.lsp.buf.definition, o)
  vim.keymap.set('n', 'gD', vim.lsp.buf.declaration, o)
  -- Neovim's own: grr references, gri implementation, K hover, gO document symbols
end })

-- Debugging: nvim-dap and nvim-dap-python, with debugpy from its own environment and the
-- project's Python for the program.
local ok_dap, dap = pcall(require, 'dap')
if ok_dap then
  local ok_py, dappy = pcall(require, 'dap-python')
  if ok_py and vim.fn.executable(home .. '/debugpy/bin/python') == 1 then
    dappy.setup(home .. '/debugpy/bin/python')
    dappy.resolve_python = smrt.python
    dappy.test_runner = 'pytest'
  end
  local w = function() return require('dap.ui.widgets') end
  local k = vim.keymap.set
  k('n', '<F5>', dap.continue, { desc = 'debug: start or continue' })
  k('n', '<F10>', dap.step_over, { desc = 'debug: step over' })
  k('n', '<F11>', dap.step_into, { desc = 'debug: step into' })
  k('n', '<F12>', dap.step_out, { desc = 'debug: step out' })
  k('n', '<leader>db', dap.toggle_breakpoint, { desc = 'debug: toggle breakpoint' })
  k('n', '<leader>dr', dap.repl.toggle, { desc = 'debug: REPL' })
  k('n', '<leader>dq', dap.terminate, { desc = 'debug: stop' })
  k('n', '<leader>ds', function() w().sidebar(w().scopes).open() end, { desc = 'debug: variables' })
  k('n', '<leader>dk', function() w().hover() end, { desc = 'debug: value under cursor' })
end

-- Findings
local k = vim.keymap.set
k('n', ']f', '<cmd>cnext<cr>', { desc = 'next finding or related line' })
k('n', '[f', '<cmd>cprev<cr>', { desc = 'previous finding or related line' })
k('n', '<leader>fl', '<cmd>botright copen<cr>', { desc = 'findings: list' })
k('n', '<leader>fd', smrt.detail, { desc = 'findings: detail' })
k('n', '<leader>fD', smrt.diff, { desc = 'findings: diff against the base' })
k('n', '<leader>fP', smrt.pr_diff, { desc = 'findings: whole PR diff' })
k('n', '<leader>fb', function() smrt.breakpoints() end, { desc = 'findings: set its breakpoints' })
k('n', '<leader>ft', function() smrt.test() end, { desc = 'findings: run its test' })
k('n', '<leader>fT', function() smrt.debug() end, { desc = 'findings: debug its test' })
k('n', '<leader>fi', smrt.info, { desc = 'findings: info' })

vim.api.nvim_create_user_command('SmrtKeys', function()
  local lines = {}
  for _, m in ipairs(vim.api.nvim_get_keymap('n')) do
    if m.desc and (m.desc:match('^findings') or m.desc:match('^debug')) then
      table.insert(lines, ('%-12s %s'):format(m.lhs:gsub(' ', '<space>'), m.desc))
    end
  end
  table.sort(lines)
  vim.list_extend(lines, { '', 'gd definition · grr references · K hover · <C-o> back · ]f/[f next/prev finding',
    'in the findings sheet: gF on any path:line opens it there' })
  vim.notify(table.concat(lines, '\n'))
end, {})
