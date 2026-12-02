#!/usr/bin/env bash
# mint_token.sh [owner/repo]: run on the HOST, from the repo's checkout, before a smrt session.
# Mints two GitHub App installation tokens for that one repo, valid for an hour:
#   read   contents read, pull requests read     (smrt-review: checkout, diff, comments)
#   write  contents write, pull requests read    (smrt-test: commit and push to the PR branch)
# and writes them, with their expiry and the App's commit identity, to
# ~/.config/smrt-review/tokens/<checkout folder>/, which that repo's dev container mounts read-only.
# The App's private key stays here on the host. Needs openssl, curl, jq and git, plus
# SMRT_APP_ID and SMRT_APP_KEY (path to the .pem), for example in ~/.config/smrt-review/app.env.
set -euo pipefail
conf="$HOME/.config/smrt-review"
if [ -f "$conf/app.env" ]; then . "$conf/app.env"; fi
: "${SMRT_APP_ID:?set SMRT_APP_ID (the GitHub App's id), e.g. in $conf/app.env}"
: "${SMRT_APP_KEY:?set SMRT_APP_KEY (path to the App's private key), e.g. in $conf/app.env}"
repo=${1:-$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}
dest="$conf/tokens/$(basename "$(git rev-parse --show-toplevel)")"   # = the container's mount
api=${SMRT_GITHUB_API:-https://api.github.com}

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
head=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
body=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$SMRT_APP_ID" | b64url)
jwt="$head.$body.$(printf %s "$head.$body" | openssl dgst -sha256 -sign "$SMRT_APP_KEY" -binary | b64url)"

call() { local auth=$1; shift
  curl -fsS -H "Authorization: Bearer $auth" -H "Accept: application/vnd.github+json" \
       -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }
inst=$(call "$jwt" "$api/repos/$repo/installation" | jq -er .id)
mint() {                                               # $1 = permissions, as JSON
  call "$jwt" -X POST "$api/app/installations/$inst/access_tokens" \
    -d "$(jq -cn --arg r "${repo#*/}" --argjson p "$1" '{repositories: [$r], permissions: $p}')"; }
read_json=$(mint '{"contents":"read","pull_requests":"read"}')      # minted first, so it expires first
write_json=$(mint '{"contents":"write","pull_requests":"read"}')
slug=$(call "$jwt" "$api/app" | jq -er .slug)
bot_id=$(call "$(jq -er .token <<<"$read_json")" "$api/users/$slug%5Bbot%5D" | jq -er .id)

umask 077; mkdir -p "$dest"; tmp=$(mktemp -d "$dest/.new.XXXX")
jq -er .token <<<"$read_json" > "$tmp/read"
jq -er .token <<<"$write_json" > "$tmp/write"
jq -er .expires_at <<<"$read_json" > "$tmp/expires"
printf '%s[bot]\n' "$slug" > "$tmp/name"               # the identity GitHub links to the App
printf '%s+%s[bot]@users.noreply.github.com\n' "$bot_id" "$slug" > "$tmp/email"
for f in read write expires name email; do mv "$tmp/$f" "$dest/$f"; done   # each swap is atomic
rmdir "$tmp"
echo "tokens for $repo in $dest, valid until $(cat "$dest/expires")"
