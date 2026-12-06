#!/usr/bin/env bash
# tests/nvim.sh: the review UI, headless, on a made-up repo with one finding. Needs smrt-nvim
# (scripts/install.sh --nvim); no network, no model. Checks the findings list, the sheet, the
# current finding, the diff against the base, and nvim-dap breakpoints and adapter.
set -euo pipefail
command -v smrt-nvim >/dev/null || { echo "no smrt-nvim: scripts/install.sh --nvim" >&2; exit 1; }
t=$(mktemp -d "${TMPDIR:-/tmp}/smrt-nvim.XXXX"); trap 'rm -rf "$t"' EXIT
cd "$t" && git init -q -b main && git config user.email t@t.invalid && git config user.name t
printf 'def total(xs):\n    return sum(xs)\n' > calc.py; mkdir tests
printf 'from calc import total\n\ndef test_total():\n    assert total([1, 2]) == 3\n' > tests/test_calc.py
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
cat > "$t/check.lua" <<'LUA'
local smrt, fails = require('smrt'), {}
local function check(c, m) if not c then table.insert(fails, m) end end
vim.cmd('Findings 7')
local S = smrt._state()
check(#S.findings == 1, 'one finding loaded')
local qf = vim.fn.getqflist()
check(#qf == 2, 'the finding and its related line in the list, got ' .. #qf)
check(vim.fn.bufname(qf[1].bufnr):match('calc.py$') and qf[1].lnum == 3, 'first entry at calc.py:3')
check(qf[2].text:match('↳') ~= nil, 'second entry is the related line')
local sheet = table.concat(vim.fn.readfile(S.sheet), '\n')
check(sheet:match('## 1%. high · calc.py:3') ~= nil, 'sheet heading')
check(sheet:match('tests/test_calc.py:4 — the test') ~= nil, 'sheet related line')
check(sheet:match('Assisted%-by: OpenCode:m1') ~= nil, 'sheet draft comment')
check(sheet:match('m2. · maintainability: nothing found') ~= nil, 'sheet lists the clean run')
vim.cmd('cfirst')
check(smrt.current() and smrt.current().id:match('%-1$') ~= nil, 'current finding from the list')
smrt.diff()
local diffs, base = 0, false
for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
  if vim.wo[w].diff then diffs = diffs + 1 end
  local b = vim.api.nvim_win_get_buf(w)
  if vim.api.nvim_buf_get_name(b):match('base ') then base = vim.api.nvim_buf_get_lines(b, 1, 2, false)[1] == '    return sum(xs)' end
end
check(diffs == 2, 'diff: two windows in diff mode, got ' .. diffs)
check(base, 'diff: the base side shows the base version')
vim.cmd('only')
check(smrt.breakpoints() == true, 'nvim-dap available')
local n = 0; for _, l in pairs(require('dap.breakpoints').get()) do n = n + #l end
check(n == 1, 'one breakpoint set, got ' .. n)
check(require('dap').adapters.python ~= nil, 'debugpy adapter registered')
vim.fn.writefile(#fails == 0 and { 'ok' } or fails, vim.env.OUT)
vim.cmd('qa!')
LUA
OUT="$t/out" smrt-nvim --headless -c "luafile $t/check.lua" >/dev/null 2>&1 || true
if [ "$(cat "$t/out" 2>/dev/null)" = ok ]; then echo "nvim UI: all checks passed"
else echo "nvim UI FAILED:" >&2; cat "$t/out" >&2 2>/dev/null || echo "(no output)" >&2; exit 1; fi
