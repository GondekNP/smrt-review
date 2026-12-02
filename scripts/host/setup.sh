#!/usr/bin/env bash
# setup.sh: run once on the HOST (again to replace the key). Stores your OpenRouter key in
# ~/.config/smrt-review/secrets/, which every smrt dev container mounts read-only and only the
# runner reads, and checks the GitHub App config that mint_token.sh needs.
# Interactive by default; or pipe the key in: setup.sh < file
set -euo pipefail
conf="$HOME/.config/smrt-review"; secrets="$conf/secrets"; keyf="$secrets/openrouter.key"
umask 077; mkdir -p "$secrets"; chmod 700 "$conf" "$secrets"

ask=1
if [ -s "$keyf" ] && [ -t 0 ]; then
  read -rp "An OpenRouter key is already stored. Replace it? [y/N] " a; [ "$a" = y ] || ask=
fi
if [ -n "$ask" ]; then
  if [ -t 0 ]; then read -rsp "OpenRouter API key (hidden; use a dedicated key with a spend cap): " k; echo
  else read -r k; fi
  [ -n "$k" ] || { echo "no key given" >&2; exit 1; }
  # Check it before storing it. The key goes to curl on stdin, never in its arguments.
  info=$(printf 'Authorization: Bearer %s\n' "$k" | curl -fsS -H @- https://openrouter.ai/api/v1/key) ||
    { echo "OpenRouter rejected that key" >&2; exit 1; }
  printf '%s\n' "$k" > "$keyf.new"; mv "$keyf.new" "$keyf"
  jq -r '.data | "stored the key \(.label // "") · spend limit: \(.limit // "none") · used so far: \(.usage)"' <<<"$info"
  jq -e '.data.limit != null' >/dev/null <<<"$info" || echo "warning: this key has no spend limit; set one on openrouter.ai" >&2
fi

# The GitHub App: mint_token.sh needs both of these, and the key must stay out of secrets/.
if [ -f "$conf/app.env" ]; then
  . "$conf/app.env"
  [ -n "${SMRT_APP_ID:-}" ] || echo "app.env: SMRT_APP_ID is missing" >&2
  [ -f "${SMRT_APP_KEY:-/nonexistent}" ] || echo "app.env: SMRT_APP_KEY doesn't point at a file" >&2
  case $(readlink -f "${SMRT_APP_KEY:-x}") in "$(readlink -f "$secrets")"/*)
    echo "app.env: move the App key out of $secrets, which containers can read" >&2 ;; esac
  echo "GitHub App: id ${SMRT_APP_ID:-?}; mint tokens per repo with scripts/host/mint_token.sh"
else
  echo "GitHub App: not set up yet. Create your own App (see PLAN.md, GitHub access), save its key"
  echo "as $conf/app.pem (mode 600) and write $conf/app.env with SMRT_APP_ID and SMRT_APP_KEY."
fi
