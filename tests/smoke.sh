#!/usr/bin/env bash
# tests/smoke.sh: smrt-review end to end against fake opencode and gh, a local "GitHub" remote
# and fake App tokens. No network, no OpenRouter key, no App. Exits non-zero on the first failure.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d "${TMPDIR:-/tmp}/smrt-smoke.XXXX"); trap 'rm -rf "$t"' EXIT
export HOME="$t/home" XDG_CONFIG_HOME="$t/home/.config" TMPDIR="$t/tmp" PATH="$src/tests/fake:$PATH"
unset GH_TOKEN GITHUB_TOKEN GIT_ASKPASS SSH_ASKPASS VSCODE_GIT_IPC_HANDLE OPENROUTER_API_KEY
mkdir -p "$TMPDIR" "$HOME"
git config --global user.name you; git config --global user.email you@example.invalid
git config --global init.defaultBranch main
pass() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

tok="$XDG_CONFIG_HOME/smrt-review/tokens"; mkdir -p "$tok"
echo ghs_READ > "$tok/read"; echo ghs_WRITE > "$tok/write"
jq -rn 'now + 3600 | todate' > "$tok/expires"
echo opencode > "$tok/app"; echo 'smrt-bot[bot]' > "$tok/name"; echo '1+smrt-bot[bot]@users.noreply.github.com' > "$tok/email"
sec="$XDG_CONFIG_HOME/smrt-review/secrets"; mkdir -p "$sec"; echo sk-or-file > "$sec/openrouter.key"
"$src/scripts/build_agents.sh" >/dev/null
grep -q '^## How this review runs' "$XDG_CONFIG_HOME/opencode/agent/review-maintainability.md" &&
  ! grep -q '^model: opus' "$XDG_CONFIG_HOME/opencode/agent/review-maintainability.md" ||
  fail "agent build: contract missing or upstream frontmatter leaked"
pass "agents build with the upstream prompt and no upstream frontmatter"

# "GitHub": a bare repo with the PR head under refs/pull/7/head. Your checkout: main, dirty.
git init -q --bare "$t/origin.git"
git clone -q "$t/origin.git" "$t/work" 2>/dev/null; cd "$t/work"
echo 'x = 1' > a.py; git add a.py; git commit -qm init; git push -q origin main
git checkout -q -b feat; echo 'x = 2' > a.py; git commit -qam feat
git push -q origin "feat:refs/pull/7/head"; head=$(git rev-parse HEAD)
git checkout -q main; git branch -q -D feat; echo 'wip' > notes.txt
jsonl=smrt-design/reviews/pr-7.jsonl

smrt-review() { "$src/bin/smrt-review" "$@"; }
smrt-review z-ai/glm-5.2 maintainability 7 2>"$t/err" || { cat "$t/err"; fail "first run"; }
[ "$(git symbolic-ref --short HEAD)" = main ] && [ -f notes.txt ] || fail "your checkout was touched"
pass "setup leaves your branch and uncommitted work alone"
jq -e --arg h "$head" 'select(.location) | .sha == $h and .location.path == "a.py"
  and .id == "maintainability-glm-5.2-\($h[0:7])-1" and .usage.cost == 0.01' "$jsonl" >/dev/null ||
  fail "finding not stamped as expected: $(cat "$jsonl")"
pass "finding stamped with the PR head, a repo-relative path and usage"
grep -qxF 'smrt-design/reviews/' .git/info/exclude && [ -z "$(git status --porcelain -- smrt-design)" ] ||
  fail "reviews not excluded from git"
pass "reviews folder excluded from git"
[ "$(jq length smrt-design/reviews/pr-7.comments.json)" = 0 ] || fail "comments pages not merged"
pass "paginated comments merged into one array"

smrt-review z-ai/glm-5.2 maintainability 7 2>"$t/err"; grep -q 'skip maintainability' "$t/err" ||
  fail "re-run not skipped"
[ "$(jq -s length "$jsonl")" = 1 ] || fail "re-run appended lines"
pass "re-run at the same head is skipped"

printf 'model,lens\nqwen/qwen3-coder,maintainability\nqwen/qwen3-coder,security\n' > "$t/m.csv"
FAKE_OPENCODE=clean smrt-review --manifest "$t/m.csv" 7 2>"$t/err" && fail "missing agent should fail the manifest"
jq -se 'any(.[]; .run | startswith("maintainability-qwen3-coder")) and
        any(.[]; .error and (.error | test("agent not installed")))' "$jsonl" >/dev/null ||
  fail "manifest rows not recorded as expected"
[ "$(tail -n +2 smrt-design/reviews/pr-7.runs.csv | wc -l)" = 4 ] || fail "runs.csv: one row per requested run, skipped ones included"
pass "manifest: a missing agent is an error record, and the other rows still run"

FAKE_OPENCODE=writes smrt-review anthropic/claude-sonnet-5.5 maintainability 7 2>/dev/null && fail "write should fail"
jq -se 'any(.[]; .error and (.error | test("read-only lens changed files: stray.txt")))' "$jsonl" >/dev/null ||
  fail "read-only violation not recorded"
pass "a lens that writes a file fails the run"

FAKE_OPENCODE=prose smrt-review moonshotai/kimi-k2 maintainability 7 2>/dev/null && fail "prose should fail"
jq -se 'any(.[]; .error and (.error | test("no parseable JSON")) and .usage.cost == 0.01)' "$jsonl" >/dev/null ||
  fail "prose-only output not recorded with usage"
pass "prose-only output is an error record, with its usage"

FAKE_OPENCODE=wrapped smrt-review qwen/qwen-4 maintainability 7 2>/dev/null || fail "wrapped JSON should parse"
jq -se 'map(select(.model == "qwen-4")) | map(.message) == ["m2", "m3"]
  and (.[0].related_locations | length) == 1' "$jsonl" >/dev/null ||
  fail "findings wrapped over several lines or after stray braces not collected exactly"
pass "a finding wrapped over several lines is collected, its nested objects and stray braces aren't"

OPENROUTER_API_KEY=sk-or-env FAKE_EXPECT_KEY=sk-or-env FAKE_OPENCODE=clean \
  smrt-review google/gemma-4 maintainability 7 2>/dev/null || fail "env key should win over the file"
pass "the OpenRouter key comes from the file, and OPENROUTER_API_KEY overrides it (CI)"

mv "$sec/openrouter.key" "$t/key.bak"
smrt-review mistralai/devstral maintainability 7 2>/dev/null && fail "should fail without a key"
jq -se 'any(.[]; .error and (.error | test("no OpenRouter key")) and (.usage | not))' "$jsonl" >/dev/null ||
  fail "missing key not recorded as an error before the model ran"
mv "$t/key.bak" "$sec/openrouter.key"
pass "without a key it records an error and never calls the model"

[ "$(git worktree list | wc -l)" = 1 ] || fail "scratch worktrees left behind"
pass "no scratch worktrees left behind"

echo claude > "$tok/app"
smrt-review z-ai/glm-5.2 maintainability 7 2>"$t/err" && fail "should refuse another App's tokens"
grep -q 'for the claude App; mint with --app opencode' "$t/err" || fail "wrong-App message: $(cat "$t/err")"
echo opencode > "$tok/app"
pass "tokens minted for another App (e.g. claude) are refused: commits stay attributed right"

rm "$tok/read"
smrt-review z-ai/glm-5.2 maintainability 7 2>"$t/err" && fail "should fail without a token"
grep -q 'mint_token.sh' "$t/err" || fail "no hint to mint tokens"
pass "without tokens it stops before any model call, pointing at mint_token.sh"
echo "all smoke tests passed"
