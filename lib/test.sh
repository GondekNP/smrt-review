#!/usr/bin/env bash
# test.sh <model> <pr> <finding-id | "your own description">
#   e.g. test.sh anthropic/claude-sonnet-5.5 123 maintainability-glm-5.2-3f9c2e1-3
# Writes one test under tests/ that fails if the finding is real, runs it, then commits and
# pushes it to the PR branch whatever the result.
model=$1 pr=$2 target=$3
. "$(dirname "$0")/run.sh"
: "${SMRT_TEST_CMD:?set it in the dev container, e.g. SMRT_TEST_CMD='pixi run pytest'}"
lens=test agent=smrt-test

# Base on the PR branch as GitHub has it now, so back-to-back runs stack rather than conflict.
# Your checkout is never touched. PRs from forks aren't supported: the App can't push there.
pj="$out/pr-$pr.pr.json"                               # written by the once-per-PR setup
[ "$(jq -r .isCrossRepository "$pj")" = false ] || { echo "PR #$pr is from a fork: smrt-test can't push there" >&2; exit 1; }
merge="refs/heads/$(jq -r .headRefName "$pj")"
url=$(bot_url origin)                                  # https as the App, whatever the remote's URL
bot_git read fetch -q "$url" "$merge"; sha=$(git rev-parse FETCH_HEAD)

# The target is an existing finding, or your own words, recorded as a finding from you.
if jq -se --arg t "$target" 'any(.[]; .id == $t and .location)' "$jsonl" >/dev/null; then fid=$target
else
  fid="you-${sha:0:7}-$(printf %s "$target" | sha256sum | cut -c1-7)"
  jq -se --arg f "$fid" 'any(.[]; .id == $f)' "$jsonl" >/dev/null ||
    jq -cn --arg f "$fid" --arg t "$target" --arg s "$sha" \
      '{id: $f, run: $f, lens: "you", model: "you", source: {name: "you"}, sha: $s,
        message: $t, run_at: (now | todate)}' >> "$jsonl"
fi
jq -c --arg f "$fid" 'select(.id == $f)' "$jsonl" > "$in/finding.json"
files=("$in/finding.json" "$out/pr-$pr.diff" "$out/pr-$pr.pr.json")
run="test-$name-$fid"                                  # one test per finding per model

skip_if_done; need_agent; need_key
err=$(bot_token write 2>&1 >/dev/null) || { log "$err"; exit 1; }   # before spending on the model
worktree "$sha"
opencode_run "Write one test that fails if the attached finding is real. PR #$pr, head $sha."
changed=$(changed_files)
outside=$(grep -v '^tests/' <<<"$changed" || true)
[ -z "$outside" ] || { log "test agent changed files outside tests/: ${outside//$'\n'/, }"; exit 1; }
[ -n "$changed" ] || { log "test agent wrote no test"; exit 1; }
collect
test_id=$(jq -r 'select(.test) | .test' <<<"$found" | head -n 1)
[ -n "$test_id" ] || { log "test agent didn't name its test"; exit 1; }

# The runner runs the test itself. The model's claim about the result doesn't count.
tlog="pr-$pr.$run.test.log"
rc=0; (cd "$wt" && env "${no_creds[@]}" -u OPENROUTER_API_KEY $SMRT_TEST_CMD "$test_id") > "$out/$tlog" 2>&1 || rc=$?
case $rc in                                            # pytest's codes: 1 = a test failed
  1) result=fails ;;                                   # as predicted: evidence for the finding
  0) result=passes ;;                                  # finding refuted; kept as a regression guard
  *) log "test didn't run cleanly (exit $rc), so no result; see $tlog"; exit 1 ;;
esac

msg=$(jq -r --arg f "$fid" --arg r "$result" --arg m "$name" --arg co "${SMRT_COAUTHOR:-}" '
  "test: \(if $r == "fails" then "expose" else "guard against" end) \($f)\n\n\(.message)\n\n"
  + "Finding: \($f)\nResult: \($r) on the PR head without this commit\n"
  + "Assisted-by: OpenCode:\($m) (smrt-test)"
  + (if $co != "" then "\nCo-authored-by: \($co)" else "" end)' "$in/finding.json")
bot_git write -C "$wt" commit -q -m "$msg"             # author = the App; you're the co-author
bot_git write -C "$wt" push -q "$url" "HEAD:$merge" || { log "push failed; the test is not on the PR"; exit 1; }
append "$(jq -cn --arg f "$fid" --arg r "$result" --arg c "$(git -C "$wt" rev-parse HEAD)" --arg t "$tlog" \
  '{tests: $f, result: $r, commit: $c, test_log: $t}')"
