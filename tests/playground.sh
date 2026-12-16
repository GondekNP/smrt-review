#!/usr/bin/env bash
# tests/playground.sh: the playground builds, its answer key matches its code, and smrt-review
# runs on it offline (no tokens, no GitHub) against the fake opencode. No network, no key. With
# pytest on the PATH, also checks the planted test failure.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d "${TMPDIR:-/tmp}/smrt-pg.XXXX"); trap 'rm -rf "$t"' EXIT
export HOME="$t/home" XDG_CONFIG_HOME="$t/home/.config" TMPDIR="$t/tmp" PATH="$src/tests/fake:$PATH"
unset GH_TOKEN GITHUB_TOKEN GIT_ASKPASS SSH_ASKPASS VSCODE_GIT_IPC_HANDLE OPENROUTER_API_KEY
mkdir -p "$TMPDIR" "$HOME"
pass() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }
b="$t/calc" r=smrt-design/reviews

"$src/scripts/playground.sh" --dest "$b" 2>/dev/null
cd "$b"
sha=$(git rev-parse HEAD)
[ "$(git rev-parse refs/smrt/pr-1)" = "$sha" ] && [ "$(git config --bool smrt.offline)" = true ] &&
  [ -s "$r/pr-1.diff" ] && [ "$(jq -r .headRefOid "$r/pr-1.pr.json")" = "$sha" ] ||
  fail "build: refs/smrt/pr-1, smrt.offline, the diff or pr.json missing"
[ -z "$(git status --porcelain)" ] || fail "build left the tree dirty: $(git status --porcelain)"
pass "builds a repo at the PR head, with the setup smrt-review needs"

# Every answer points at a line the PR added: pre-existing issues are out of scope for a lens.
added=$(git diff -U0 main...HEAD | awk '/^\+\+\+ b\//{f=substr($0,7)} /^@@/{split($3,a,","); s=substr(a[1],2);
  n=(a[2]=="")?1:a[2]; for(i=0;i<n;i++) print f":"s+i}')
while read -r at; do grep -qxF "$at" <<<"$added" || fail "answer at $at isn't on a line the PR added"; done \
  < <(jq -r 'select(.model == "answer-key") | "\(.location.path):\(.location.range.start.line)"' "$r/pr-1.jsonl")
[ "$(jq -s 'map(select(.model == "answer-key" and .sha == "'"$sha"'")) | length' "$r/pr-1.jsonl")" = \
  "$(wc -l < "$src/playground/calc/answers.jsonl")" ] || fail "answer key not stamped with the head"
pass "the answer key is stamped with the head, and every answer is on a line the PR added"

if command -v pytest >/dev/null; then
  out=$(pytest -q -p no:cacheprovider 2>&1 || true)
  grep -q '1 failed, 4 passed' <<<"$out" && grep -q 'FAILED tests/test_calc.py::test_total' <<<"$out" ||
    fail "expected only test_total to fail: $out"
  find . -name __pycache__ -prune -exec rm -rf {} +
  pass "pytest: only test_total fails, as planted"
else echo "skip pytest isn't installed"; fi

# smrt-review, offline: no tokens folder at all, so any GitHub call would fail.
sec="$XDG_CONFIG_HOME/smrt-review/secrets"; mkdir -p "$sec"; echo sk-or-file > "$sec/openrouter.key"
"$src/scripts/build_agents.sh" >/dev/null
"$src/bin/smrt-review" z-ai/glm-5.2 maintainability 1 2>"$t/err" || { cat "$t/err"; fail "offline run"; }
jq -e --arg s "$sha" 'select(.model == "glm-5.2" and .location) | .sha == $s' "$r/pr-1.jsonl" >/dev/null ||
  fail "no finding from the offline run"
pass "smrt-review runs offline on it, with no tokens"

"$src/scripts/playground.sh" --dest "$b" 2>/dev/null
[ "$(git rev-parse HEAD)" = "$sha" ] &&
  [ "$(jq -s 'map(select(.model == "glm-5.2")) | length' "$r/pr-1.jsonl")" = 1 ] &&
  [ "$(jq -s 'map(select(.model == "answer-key")) | length' "$r/pr-1.jsonl")" = \
    "$(wc -l < "$src/playground/calc/answers.jsonl")" ] || fail "rebuild changed the head or lost or doubled findings"
pass "a rebuild keeps the head SHA and earlier findings, without doubling the answer key"

git config --unset smrt.offline; git update-ref -d refs/smrt/pr-1
git remote add origin https://github.com/example/none 2>/dev/null
"$src/bin/smrt-review" z-ai/glm-5.2 maintainability 1 2>"$t/err" && fail "should need tokens without smrt.offline"
grep -q 'mint_token.sh' "$t/err" || fail "without smrt.offline: $(cat "$t/err")"
pass "without smrt.offline it goes to GitHub as usual (and needs tokens)"
echo "all playground tests passed"
