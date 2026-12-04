#!/usr/bin/env bash
# mint_token.sh [--app NAME] [--read-only] [--dest DIR] [owner/repo]: run on the HOST, from a
# checkout, before a session.
# Mints two installation tokens of the GitHub App NAME (default: opencode, which smrt-* uses)
# for that one repo, valid for an hour:
#   read   contents read, pull requests read     (smrt-review: fetch, diff, comments)
#   write  contents write, pull requests read    (smrt-test: commit and push to the PR branch)
# and writes them, with their expiry, the App's name and its commit identity, to
# ~/.config/smrt-review/tokens/<checkout folder>/, which that repo's dev container mounts read-only.
# --read-only mints only the read token; --dest writes to DIR instead (no checkout needed, but
# owner/repo is then required). scripts/host/review.sh uses both.
#
# Each App is configured in ~/.config/smrt-review/apps/NAME.env (scripts/host/setup.sh checks it):
#   SMRT_APP_ID=<the App ID>
#   SMRT_APP_KEY=<path to the .pem>          # a key in a file, or:
#   SMRT_APP_SIGN_CMD='<command>'            # a key held elsewhere, e.g. on a YubiKey
# SMRT_APP_SIGN_CMD runs with the file to sign as $1 and must print the raw RS256 (PKCS#1 v1.5,
# SHA-256) signature on stdout. For a key in a YubiKey's PIV slot 9c, with OpenSC's pkcs11-tool
# and Yubico's ykcs11 module (it asks for the PIN, then the key waits for a touch):
#   SMRT_APP_SIGN_CMD='pkcs11-tool --module /usr/lib/x86_64-linux-gnu/libykcs11.so.2 --login
#     --sign --mechanism SHA256-RSA-PKCS --id 02 --input-file "$1"'
# The key never comes into a container. Needs openssl, curl, jq and git.
set -euo pipefail
conf="$HOME/.config/smrt-review"
app=opencode ro= dest=
use() { echo "usage: mint_token.sh [--app NAME] [--read-only] [--dest DIR] [owner/repo]" >&2; exit 2; }
while [ $# -gt 0 ]; do case $1 in
  --app) app=${2:-}; [ -n "$app" ] || use; shift 2 ;;
  --read-only) ro=1; shift ;;
  --dest) dest=${2:-}; [ -n "$dest" ] || use; shift 2 ;;
  -*) use ;;
  *) break ;; esac; done
[[ $app =~ ^[a-z0-9-]+$ ]] || { echo "app names are lowercase letters, digits and dashes" >&2; exit 2; }
env="$conf/apps/$app.env"
[ -f "$env" ] || { echo "no $env: see PLAN.md (GitHub access), then run scripts/host/setup.sh" >&2; exit 1; }
SMRT_APP_ID= SMRT_APP_KEY= SMRT_APP_SIGN_CMD=
. "$env"
: "${SMRT_APP_ID:?set SMRT_APP_ID in $env}"
[ -n "$SMRT_APP_SIGN_CMD$SMRT_APP_KEY" ] || { echo "set SMRT_APP_KEY or SMRT_APP_SIGN_CMD in $env" >&2; exit 1; }
if [ -n "$dest" ]; then repo=${1:?with --dest, give owner/repo}
else
  repo=${1:-$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}
  dest="$conf/tokens/$(basename "$(git rev-parse --show-toplevel)")"   # = the container's mount
fi
api=${SMRT_GITHUB_API:-https://api.github.com}

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
head=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
body=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$SMRT_APP_ID" | b64url)
printf %s "$head.$body" > "$work/jwt-input"
if [ -n "$SMRT_APP_SIGN_CMD" ]; then
  echo "signing for the $app App with: ${SMRT_APP_SIGN_CMD%% *}" >&2
  sh -c "$SMRT_APP_SIGN_CMD" sign "$work/jwt-input" > "$work/sig" ||
    { echo "signing failed (YubiKey plugged in? right PIN? touched it?)" >&2; exit 1; }
else
  openssl dgst -sha256 -sign "$SMRT_APP_KEY" -binary "$work/jwt-input" > "$work/sig"
fi
jwt="$head.$body.$(b64url < "$work/sig")"             # one signature per mint: one touch

call() { local auth=$1; shift                         # the credential goes on stdin, never argv
  curl -fsS -H @- -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
       "$@" <<<"Authorization: Bearer $auth"; }
inst=$(call "$jwt" "$api/repos/$repo/installation" | jq -er .id) ||
  { echo "the $app App isn't installed on $repo, or its key or ID is wrong" >&2; exit 1; }
mint() {                                               # $1 = permissions, as JSON
  call "$jwt" -X POST "$api/app/installations/$inst/access_tokens" \
    -d "$(jq -cn --arg r "${repo#*/}" --argjson p "$1" '{repositories: [$r], permissions: $p}')"; }
read_json=$(mint '{"contents":"read","pull_requests":"read"}')      # minted first, so it expires first
if [ -z "$ro" ]; then write_json=$(mint '{"contents":"write","pull_requests":"read"}'); fi
slug=$(call "$jwt" "$api/app" | jq -er .slug)
bot_id=$(call "$(jq -er .token <<<"$read_json")" "$api/users/$slug%5Bbot%5D" | jq -er .id)

umask 077; mkdir -p "$dest"; tmp=$(mktemp -d "$dest/.new.XXXX")
jq -er .token <<<"$read_json" > "$tmp/read"
files="read expires app name email"
if [ -z "$ro" ]; then jq -er .token <<<"$write_json" > "$tmp/write"; files="$files write"; fi
jq -er .expires_at <<<"$read_json" > "$tmp/expires"
echo "$app" > "$tmp/app"                               # smrt-* checks it's the opencode App
printf '%s[bot]\n' "$slug" > "$tmp/name"               # the identity GitHub links to the App
printf '%s+%s[bot]@users.noreply.github.com\n' "$bot_id" "$slug" > "$tmp/email"
for f in $files; do mv "$tmp/$f" "$dest/$f"; done    # each swap is atomic
rmdir "$tmp"
echo "$app App ($slug[bot]) ${ro:+read-only }tokens for $repo in $dest, valid until $(cat "$dest/expires")" >&2
