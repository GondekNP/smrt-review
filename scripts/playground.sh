#!/usr/bin/env bash
# playground.sh [--no-answers] [--dest DIR] [case]: build a playground PR (default: calc) into a
# real git repo, by default playground/build/<case>, ready for smrt-review and smrt-nvim.
#
# playground/<case>/ holds the PR as plain files: base/ and pr/ (two full trees), pr.json (title,
# body, branches) and answers.jsonl (the issues planted in it, written as findings). This script
# commits base/ on main and pr/ on the head branch, then does smrt-review's once-per-PR setup
# locally: refs/smrt/pr-<N>, the diff, pr.json and comments.json. It sets smrt.offline in the
# repo's git config, so smrt-review uses those instead of going to GitHub.
#
# The commits have fixed dates and authors, so the head SHA is the same on every build: findings
# from earlier model runs stay valid, and their reviews folder is kept across rebuilds. The answer
# key is added to the findings as model "answer-key" (lens "playground"), so the review UI has
# something to show; --no-answers leaves it out. A verify lens would see it as another model's
# findings, so leave it out when running verify.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
answers=1 dest= case=
while [ $# -gt 0 ]; do case $1 in
  --no-answers) answers= ; shift ;;
  --dest) dest=$2; shift 2 ;;
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  -*) echo "usage: playground.sh [--no-answers] [--dest DIR] [case]" >&2; exit 2 ;;
  *) case=$1; shift ;;
esac; done
case=${case:-calc}
p="$src/playground/$case"
[ -d "$p/base" ] && [ -d "$p/pr" ] && [ -f "$p/pr.json" ] || { echo "no playground case: $p" >&2; exit 2; }
b=${dest:-$src/playground/build/$case}
pr=$(jq -r .number "$p/pr.json") base=$(jq -r .baseRefName "$p/pr.json") head=$(jq -r .headRefName "$p/pr.json")
r=smrt-design/reviews

# Keep earlier runs' results: they cost money, and the head SHA won't change.
keep=
if [ -d "$b/$r" ]; then keep=$(mktemp -d "${TMPDIR:-/tmp}/smrt-playground.XXXX"); cp -a "$b/$r/." "$keep/"; fi
mkdir -p "$b"; find "$b" -mindepth 1 -delete; cd "$b"   # emptied, not removed: a shell in it survives

export GIT_AUTHOR_NAME=playground GIT_AUTHOR_EMAIL=playground@example.invalid \
       GIT_COMMITTER_NAME=playground GIT_COMMITTER_EMAIL=playground@example.invalid
g() { git -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
g init -q -b "$base"
cp -a "$p/base/." .; g add -A
GIT_AUTHOR_DATE=2026-01-01T00:00:00Z GIT_COMMITTER_DATE=2026-01-01T00:00:00Z g commit -qm "$case: base"
g checkout -q -b "$head"
g rm -rq .; cp -a "$p/pr/." .; g add -A
GIT_AUTHOR_DATE=2026-01-02T00:00:00Z GIT_COMMITTER_DATE=2026-01-02T00:00:00Z g commit -qm "$(jq -r .title "$p/pr.json")"
sha=$(git rev-parse HEAD)

# smrt-review's setup, done here instead of from GitHub (bin/smrt-review skips it: smrt.offline).
git config smrt.offline true
git update-ref "refs/smrt/pr-$pr" "$sha"
mkdir -p "$r"; echo "$r/" >> .git/info/exclude
if [ -n "$keep" ]; then cp -a "$keep/." "$r/"; rm -rf "$keep"; fi
git diff "$base...$head" > "$r/pr-$pr.diff"
jq --arg s "$sha" '. + {headRefOid: $s}' "$p/pr.json" > "$r/pr-$pr.pr.json"
echo '[]' > "$r/pr-$pr.comments.json"

# The answer key, stamped like a run's findings (replacing any earlier copy).
jsonl="$r/pr-$pr.jsonl"; touch "$jsonl"
jq -c 'select(.model != "answer-key")' "$jsonl" > "$jsonl.tmp"; mv "$jsonl.tmp" "$jsonl"
if [ -n "$answers" ] && [ -f "$p/answers.jsonl" ]; then
  run="playground-answer-key-${sha:0:7}"
  jq -c --arg r "$run" --arg s "$sha" -n '[inputs] | to_entries[] | .value + {id: "\($r)-\(.key + 1)",
      run: $r, model: "answer-key", model_slug: "answer-key", lens: "playground", sha: $s,
      source: {name: "answer-key"}, run_at: "2026-01-02T00:00:00Z"}' "$p/answers.jsonl" >> "$jsonl"
fi

n=$(jq -s 'map(select(.location and .model != "answer-key")) | length' "$jsonl")
echo "playground $case: PR #$pr at ${sha:0:7} in $b" >&2
echo "  $( [ -n "$answers" ] && echo "answer key: $(wc -l < "$p/answers.jsonl") findings" || echo "no answer key")," \
     "model findings kept: $n" >&2
echo "  look:   cd $b && smrt-nvim +'Findings $pr'" >&2
echo "  review: cd $b && smrt-review --manifest $src/manifests/quick.csv $pr" >&2
