#!/usr/bin/env bash
# entrypoint.sh owner/repo PR: the standalone image's one job. stdin is a tar of
#   tokens/{read,expires,app,name,email}   the App's read token, minted on the host
#   secrets/openrouter.key
#   manifest.csv                            model,lens rows
#   reviews/                                this PR's earlier results, if any (so done runs skip)
# It clones the repo as the App, runs smrt-review, and writes the reviews folder to stdout as a
# tar. Everything else goes to stderr. Exits with smrt-review's status.
set -euo pipefail
repo=${1:-} pr=${2:-}
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && $pr =~ ^[0-9]+$ ]] ||
  { echo "usage: (tar of inputs) | docker run -i smrt-review owner/repo PR" >&2; exit 2; }
umask 077
mkdir -p "$HOME" "$TMPDIR" /work/in /work/out /work/repo "$XDG_CONFIG_HOME"
cp -R /opt/smrt/config/. "$XDG_CONFIG_HOME/"         # the lenses; OpenCode writes here too
tar -x -C /work/in --no-same-owner                     # stdin
[ -s /work/in/manifest.csv ] || { echo "no manifest.csv in the input" >&2; exit 2; }
if [ -d /work/in/reviews ]; then cp -R /work/in/reviews/. /work/out/; fi
export SMRT_TOKEN_DIR=/work/in/tokens SMRT_SECRETS_DIR=/work/in/secrets SMRT_OUT=/work/out

# An empty repo with GitHub as origin: smrt-review fetches the PR head into it as the App, with
# every object it needs (no lazy fetches, which would need a credential the model doesn't have).
git -C /work/repo init -q
git -C /work/repo remote add origin "https://github.com/$repo"
rc=0
(cd /work/repo && smrt-review --manifest /work/in/manifest.csv "$pr") >&2 || rc=$?
tar -C /work/out -c .
exit "$rc"
