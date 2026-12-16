#!/usr/bin/env bash
# tests/nvim.sh: the review UI, headless, on a made-up repo with one finding. Needs smrt-nvim
# (scripts/install.sh --nvim); no network, no model. Checks the findings (as diagnostics, in
# Trouble, with their tags), the layout, the sheet, the current finding, the diff against the
# base (diffview), and breakpoints. With a Python that has pytest ($SMRT_PYTHON, or python3),
# also runs the finding's test with neotest (it fails: the bug is real) and debugs it, stopping
# at the finding's breakpoint.
set -euo pipefail
command -v smrt-nvim >/dev/null || { echo "no smrt-nvim: scripts/install.sh --nvim" >&2; exit 1; }
t=$(mktemp -d "${TMPDIR:-/tmp}/smrt-nvim.XXXX"); bg=; trap '[ -z "$bg" ] || kill "$bg" 2>/dev/null; rm -rf "$t"' EXIT
export XDG_STATE_HOME="$t/state"                      # swap files and logs stay in here
cd "$t" && git init -q -b main && git config user.email t@t.invalid && git config user.name t
printf 'def total(xs):\n    return sum(xs)\n' > calc.py; mkdir tests
printf 'from calc import total\n\ndef test_total():\n    assert total([1, 2]) == 3\n' > tests/test_calc.py
printf '[tool.pytest.ini_options]\npythonpath = ["."]\n' > pyproject.toml
git add -A && git commit -qm base && git checkout -qb feat
printf 'def total(xs):\n    s = 0\n    for x in xs[1:]:\n        s += x\n    return s\n' > calc.py && git commit -qam feat
sha=$(git rev-parse HEAD); r=smrt-design/reviews; mkdir -p "$r"
jq -cn --arg s "$sha" '{id: "maintainability-m1-\($s[0:7])-1", run: "maintainability-m1-\($s[0:7])", model: "m1",
  lens: "maintainability", sha: $s, run_at: "2026-12-06T00:00:00Z", message: "total() skips the first element.",
  priority: "high", code: {value: "maintainability/off-by-one"}, location: {path: "calc.py", range: {start: {line: 3}}},
  related_locations: [{message: "the test that should catch it", location: {path: "tests/test_calc.py", range: {start: {line: 4}}}}],
  detail: "The slice starts at 1.", repro: {input: "[1, 2]", breakpoints: ["calc.py:4"], test: "tests/test_calc.py::test_total"}}' > "$r/pr-7.jsonl"
jq -cn --arg s "$sha" '{run: "maintainability-m2-\($s[0:7])", id: "x", model: "m2", lens: "maintainability", sha: $s,
  run_at: "2026-12-06T00:00:01Z", no_findings: true, note: "looked"}' >> "$r/pr-7.jsonl"
echo '{"baseRefName": "main"}' > "$r/pr-7.pr.json"
# PR 8: three findings that share lines, as real reviews do: B's line is A's, C's line is B's
# related line, and A and C share a related line. ]f must step through them in order, with the
# list and the detail on the finding it stepped to.
for x in 'A high 3 tests/test_calc.py 4' 'B medium 3 calc.py 5' 'C low 5 tests/test_calc.py 4'; do
  read -r n p l rp rl <<<"$x"
  jq -cn --arg s "$sha" --arg n "$n" --arg p "$p" --argjson l "$l" --arg rp "$rp" --argjson rl "$rl" \
    '{id: "m-\($n)", run: "maintainability-m1-\($s[0:7])", model: "m1", lens: "maintainability", sha: $s,
      run_at: "2026-12-06T00:00:00Z", message: "finding \($n)", priority: $p, location: {path: "calc.py", range: {start: {line: $l}}},
      related_locations: [{message: "related to \($n)", location: {path: $rp, range: {start: {line: $rl}}}}]}'
done > "$r/pr-8.jsonl"
cat > "$t/check.lua" <<'LUA'
local smrt, fails = require('smrt'), {}
local function check(c, m) if not c then table.insert(fails, m) end end
local function wait(ms, f) return vim.wait(ms, f, 50) end
local function wins_by_ft(ft)
  local r = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == ft then table.insert(r, w) end
  end
  return r
end
vim.o.columns, vim.o.lines = 200, 50
local code = vim.api.nvim_get_current_win()
vim.cmd('Findings 7')
local S = smrt._state()
-- calc.py is open, and changed, in another Neovim: its swap file must not stop :Findings (E325)
check(S.root ~= nil and vim.bo[vim.fn.bufnr(S.root .. '/calc.py')].readonly,
  'a file another Neovim has open is loaded read-only, and :Findings carries on')
check(#S.findings == 1, 'one finding loaded')
-- as diagnostics: the finding at calc.py:3, its related line at tests/test_calc.py:4
local ds = vim.diagnostic.get(nil, { namespace = smrt.ns })
check(#ds == 2, 'two diagnostics (finding, related), got ' .. #ds)
local fd = vim.tbl_filter(function(d) return d.user_data.kind == 'finding' end, ds)[1]
check(fd and vim.api.nvim_buf_get_name(fd.bufnr):match('calc.py$') and fd.lnum == 2, 'finding diagnostic at calc.py:3')
check(fd and fd.severity == vim.diagnostic.severity.ERROR, 'high is an error')
check(fd and fd.user_data.group == '#1 high · calc.py:3 · ⏺ 1 · test · m1', 'tags: ' .. (fd and fd.user_data.group or '?'))
-- the layout: findings (Trouble) and the detail on the right, files on the left
check(wait(5000, function() return #wins_by_ft('trouble') == 1 end), 'the findings panel is open')
check(wait(5000, function() return #wins_by_ft('neo-tree') == 1 end), 'the files panel is open')
local tw, nw = wins_by_ft('trouble')[1], wins_by_ft('neo-tree')[1]
if tw and nw then
  local cc = vim.api.nvim_win_get_position(code)[2]
  check(vim.api.nvim_win_get_position(nw)[2] < cc, 'files left of the code')
  check(vim.api.nvim_win_get_position(tw)[2] > cc, 'findings right of the code')
  local n = 0
  wait(3000, function()
    local ls = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(tw), 0, -1, false)
    n = #vim.tbl_filter(function(l) return l:match('#1 high') or l:match('calc.py:3') or l:match('↳ test_calc.py:4') end, ls)
    return n >= 3 end)
  check(n >= 3, 'the findings panel: the finding, its line and its related line')
end
local sheet = table.concat(vim.fn.readfile(S.sheet), '\n')
check(sheet:match('## 1%. high · calc.py:3') ~= nil, 'sheet heading')
check(sheet:match('tests/test_calc.py:4 — the test') ~= nil, 'sheet related line')
check(sheet:match('Assisted%-by: OpenCode:m1') ~= nil, 'sheet draft comment')
check(sheet:match('m2. · maintainability: nothing found') ~= nil, 'sheet lists the clean run')
local sw = vim.tbl_filter(function(w) return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == S.sheet end,
  vim.api.nvim_tabpage_list_wins(0))[1]
check(sw ~= nil, 'the detail is open')
check(sw and tw and vim.api.nvim_win_get_position(sw)[2] == vim.api.nvim_win_get_position(tw)[2]
  and vim.api.nvim_win_get_position(sw)[1] > vim.api.nvim_win_get_position(tw)[1], 'the detail is under the findings')
-- the current finding: from the code, at its line
vim.api.nvim_set_current_win(code)
vim.cmd('edit ' .. S.root .. '/calc.py'); vim.api.nvim_win_set_cursor(0, { 3, 0 })
check(smrt.current() and smrt.current().id:match('%-1$') ~= nil, 'current finding from the code')
-- the diff: diffview, base against the checkout
smrt.diff()
check(wait(10000, function()
  local n = 0
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do if vim.wo[w].diff then n = n + 1 end end
  return n == 2 end), 'diffview: two windows in diff mode')
pcall(vim.cmd, 'DiffviewClose')
vim.api.nvim_set_current_win(code)
check(smrt.breakpoints() == true, 'breakpoints set')
local n = 0; for _, l in pairs(require('dap.breakpoints').get()) do n = n + #l end
check(n == 1, 'one breakpoint set, got ' .. n)
check(require('dap').adapters.python ~= nil, 'debugpy adapter registered')
-- neotest's results, as it reports them: a run that never reached the test (no pytest, a broken
-- import) is "failed" with no pytest report, and must not read as the finding reproduced
local f1 = S.findings[1]
S.tests['fake::t'] = f1.id
smrt.on_result('fake::t', { status = 'failed', errors = {}, output = '/dev/null' })
check(f1.result == 'error' and smrt.tags(f1):match('test !') ~= nil,
  'a failed run with no pytest report is an error (test !): ' .. tostring(f1.result) .. ', ' .. smrt.tags(f1))
smrt.on_result('fake::t', { status = 'failed', short = 'E  assert 2 == 3', errors = { { line = 4, message = 'assert 2 == 3' } } })
check(f1.result == 'failed', 'with pytest\'s report it is a failure: ' .. tostring(f1.result))
f1.result = nil; S.tests['fake::t'] = nil
if vim.env.PYTEST == '1' then
  smrt.test()
  check(wait(60000, function() return S.findings[1].result ~= nil end), 'neotest ran the test')
  check(S.findings[1].result == 'failed', 'the test fails (the bug is real): ' .. tostring(S.findings[1].result))
  local d
  wait(5000, function()
    d = vim.tbl_filter(function(x) return x.user_data.kind == 'finding' end, vim.diagnostic.get(nil, { namespace = smrt.ns }))[1]
    return d and d.user_data.group:match('test ✗') ~= nil end)
  check(d and d.user_data.group:match('test ✗') ~= nil, 'tags show the failed test: ' .. (d and d.user_data.group or '?'))
  local dap = require('dap')
  smrt.debug()
  check(wait(60000, function() local s = dap.session(); return s and s.current_frame ~= nil end), 'the debugger stops')
  local s = dap.session()
  local frame = s and s.current_frame
  check(frame and frame.source and frame.source.path:match('calc.py$') and frame.line == 4,
    'stopped at calc.py:4, got ' .. (frame and ((frame.source or {}).path or '?') .. ':' .. tostring(frame.line) or 'none'))
  check(wait(5000, function() return #wins_by_ft('dapui_scopes') == 1 end), 'the variables panel opens')
  pcall(dap.terminate)
  wait(3000, function() return dap.session() == nil end)
end
-- stepping through findings that share lines (PR 8)
vim.api.nvim_set_current_win(code)
vim.cmd('Findings 8')
S = smrt._state()
check(#S.findings == 3, 'PR 8: three findings loaded, got ' .. #S.findings)
wait(3000, function()
  local ls = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins_by_ft('trouble')[1]), 0, -1, false)
  return #vim.tbl_filter(function(l) return l:match('#3 low') end, ls) > 0 end)
vim.wait(300)
local want = { { 'test_calc.py', 4, 'm-A' }, { 'calc.py', 3, 'm-B' }, { 'calc.py', 5, 'm-B' },
               { 'calc.py', 5, 'm-C' }, { 'test_calc.py', 4, 'm-C' } }
for i, w in ipairs(want) do
  local function here() return ('%s:%d'):format(vim.fs.basename(vim.api.nvim_buf_get_name(0)), vim.fn.line('.')) end
  vim.api.nvim_feedkeys(vim.keycode(']f'), 'x', false)
  vim.wait(1000, function() return here() == w[1] .. ':' .. w[2] and S.last == w[3] and S.shown == w[3] end, 20)
  local at = here()
  check(at == w[1] .. ':' .. w[2] and S.last == w[3] and S.shown == w[3],
    ('PR 8, ]f #%d: want %s:%d on %s, got %s on %s (detail %s)'):format(i, w[1], w[2], w[3], at, tostring(S.last), tostring(S.shown)))
end
vim.fn.writefile(#fails == 0 and { 'ok' } or fails, vim.env.OUT)
vim.cmd('qa!')
LUA
py=${SMRT_PYTHON:-$(command -v python3 || true)}
pytest=0; [ -n "$py" ] && "$py" -c 'import pytest' 2>/dev/null && pytest=1
[ $pytest = 1 ] || echo "(no pytest in ${py:-python3}: skipping the test run and the debugger; set SMRT_PYTHON)" >&2
# another Neovim with calc.py open and changed, so it has a swap file
smrt-nvim --headless -c 'normal! Ox' calc.py >/dev/null 2>&1 & bg=$!
for _ in $(seq 50); do [ -n "$(ls "$XDG_STATE_HOME"/smrt-nvim/swap/ 2>/dev/null)" ] && break; sleep 0.1; done
[ -n "$(ls "$XDG_STATE_HOME"/smrt-nvim/swap/ 2>/dev/null)" ] || { echo "the other Neovim made no swap file" >&2; exit 1; }
OUT="$t/out" PYTEST=$pytest SMRT_PYTHON="$py" timeout 300 smrt-nvim --headless -c "luafile $t/check.lua" >"$t/log" 2>&1 || true
if [ "$(cat "$t/out" 2>/dev/null)" = ok ]; then echo "nvim UI: all checks passed"
else echo "nvim UI FAILED:" >&2; cat "$t/out" >&2 2>/dev/null || { echo "(no output)" >&2; tail -20 "$t/log" >&2; }; exit 1; fi
