#!/usr/bin/env bash
# review.sh [--app NAME] [--out DIR] [--image IMG] owner/repo PR <manifest.csv | model lens>
#
# Run on the HOST: smrt-review's standalone mode. Reviews a PR in the smrt-review image, from a
# fresh clone made inside the container, with read-only lenses that never run the PR's code. No
# dev container, no VS Code, no mounts. Needs Docker, the image (docker build -t smrt-review -f
# image/Dockerfile .) and the host setup (scripts/host/setup.sh: the OpenRouter key, the App).
#
#   1. mints a read-only token for that repo into a private temp folder (mint_token.sh)
#   2. sends it, the OpenRouter key, the manifest and this PR's earlier results to the container
#      on stdin; the container runs locked down: read-only root, a tmpfs, no capabilities
#   3. unpacks the results it writes to stdout into --out: by default the repo's own
#      smrt-design/reviews/ if you run this inside a checkout of it, else ./smrt-reviews/<owner>-<repo>
#
# Runs already done at the PR's head are skipped, as in the dev container. Exits non-zero if any
# run failed (it's recorded as an error line, and retried next time).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
use() { sed -n '2p' "$0" | sed 's/^# /usage: /' >&2; exit 2; }
app=opencode out= image=${SMRT_IMAGE:-smrt-review}
while [ $# -gt 0 ]; do case $1 in
  --app) app=${2:-}; shift 2 ;;
  --out) out=${2:-}; shift 2 ;;
  --image) image=${2:-}; shift 2 ;;
  -h|--help) use ;;
  -*) use ;;
  *) break ;; esac; done
[ $# -eq 3 ] || [ $# -eq 4 ] || use
repo=$1 pr=$2
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && $pr =~ ^[0-9]+$ ]] || use
docker image inspect "$image" >/dev/null 2>&1 ||
  { echo "no image $image: docker build -t smrt-review -f image/Dockerfile . (from smrt-review)" >&2; exit 1; }

# Where results go. Inside a checkout of this repo: next to the dev container's, so either mode
# skips runs the other already did.
if [ -z "$out" ]; then
  origin=$(git remote get-url origin 2>/dev/null | sed -E 's#^.*github\.com[:/]##; s#\.git$##' || true)
  if [ "$origin" = "$repo" ]; then
    root=$(git rev-parse --show-toplevel); out="$root/smrt-design/reviews"
    exclude=$(git rev-parse --git-path info/exclude); mkdir -p "$(dirname "$exclude")"
    grep -qxF smrt-design/reviews/ "$exclude" 2>/dev/null || echo smrt-design/reviews/ >> "$exclude"
  else
    out="$PWD/smrt-reviews/${repo/\//-}"
  fi
fi
mkdir -p "$out"

umask 077
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/in/tokens" "$work/in/secrets" "$work/in/reviews" "$work/out"

if [ $# -eq 4 ]; then printf 'model,lens\n%s,%s\n' "$3" "$4" > "$work/in/manifest.csv"
else [ -f "$3" ] || { echo "no manifest: $3" >&2; exit 2; }; cp "$3" "$work/in/manifest.csv"; fi

"$here/mint_token.sh" --app "$app" --read-only --dest "$work/in/tokens" "$repo"
keyf="${SMRT_SECRETS_DIR:-$HOME/.config/smrt-review/secrets}/openrouter.key"
if [ -n "${OPENROUTER_API_KEY:-}" ]; then printf '%s\n' "$OPENROUTER_API_KEY" > "$work/in/secrets/openrouter.key"
elif [ -s "$keyf" ]; then cp "$keyf" "$work/in/secrets/openrouter.key"
else echo "no OpenRouter key: run scripts/host/setup.sh" >&2; exit 1; fi
for f in "$out/pr-$pr.jsonl" "$out/pr-$pr.runs.csv"; do
  if [ -f "$f" ]; then cp "$f" "$work/in/reviews/"; fi
done

# The container: nothing writable but its tmpfs, no capabilities, not root, nothing mounted.
rc=0
tar -C "$work/in" -c . |
  docker run --rm -i --read-only --tmpfs /work:rw,noexec,nosuid,size=4g,mode=1777 \
    --cap-drop ALL --security-opt no-new-privileges --pids-limit 512 --memory "${SMRT_MEMORY:-4g}" \
    "$image" "$repo" "$pr" > "$work/out.tar" || rc=$?

[ -s "$work/out.tar" ] || { echo "the container sent no results (exit $rc)" >&2; exit $(( rc ? rc : 1 )); }

# Unpack only plain files named like the runner's (pr-<N>.*), nothing else the container sent.
bad=$(tar -tvf "$work/out.tar" | awk '$1 !~ /^[-d]/' | head -1)
[ -z "$bad" ] || { echo "refusing the container's output: not a plain file: $bad" >&2; exit 1; }
tar -tf "$work/out.tar" | grep -vxE '\./|\./pr-[0-9]+\.[A-Za-z0-9._-]+' | grep -q . &&
  { echo "refusing the container's output: unexpected names" >&2; exit 1; }
tar -x -C "$work/out" --no-same-owner --no-same-permissions -f "$work/out.tar"
for f in "$work"/out/pr-*; do if [ -f "$f" ]; then cp "$f" "$out/"; fi; done
echo "results: $out/pr-$pr.jsonl" >&2
exit "$rc"
