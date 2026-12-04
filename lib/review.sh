#!/usr/bin/env bash
# review.sh <model> <lens> <pr>   e.g. review.sh z-ai/glm-5.2 maintainability 123
# Read-only. Assumes smrt-review did the once-per-PR setup: the PR head fetched into
# refs/smrt/pr-<N> (your own checkout is never touched), and in $out the diff, pr.json
# (title, body) and comments.json (posted review comments).
model=$1 lens=$2 pr=$3
. "$(dirname "$0")/run.sh"
sha=$(git rev-parse "refs/smrt/pr-$pr")               # full SHA: GitHub's comment API needs it
agent="review-$lens"

files=("$out/pr-$pr.diff" "$out/pr-$pr.pr.json")      # see "What each lens sees"
case $lens in
  verify)   jq -c --arg s "$sha" --arg m "$name" 'select(.location and .sha == $s and .model != $m)' \
              "$jsonl" > "$in/findings.jsonl"
            files+=("$in/findings.jsonl") ;;
  followup) jq -c --arg s "$sha" 'select((.location or .tests) and .sha != $s)' "$jsonl" > "$in/findings.jsonl"
            files+=("$in/findings.jsonl" "$out/pr-$pr.comments.json") ;;
esac
run="$lens-$name-${sha:0:7}"
case $lens in verify|followup)                         # new inputs at the same sha = a new run
  run="$run-$(cat "${files[@]}" | sha256sum | cut -c1-7)" ;; esac

skip_if_done; need_agent; need_key; worktree "$sha"
opencode_run "Review PR #$pr (head $sha). The diff and PR description are attached, and are also in $inputs/ in this tree, a scratch copy of the PR head."
changed=$(changed_files)
[ -z "$changed" ] || { log "read-only lens changed files: ${changed//$'\n'/, }"; exit 1; }
collect; append
