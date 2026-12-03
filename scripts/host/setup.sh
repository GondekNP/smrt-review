#!/usr/bin/env bash
# setup.sh: run on the HOST, once and after any change. Stores your OpenRouter key in
# ~/.config/smrt-review/secrets/ (every smrt dev container mounts it read-only; only the runner
# reads it), and checks each GitHub App's config in ~/.config/smrt-review/apps/<name>.env.
# Interactive by default; or pipe a new key in: setup.sh < file. Re-running keeps a stored key.
set -euo pipefail
conf="$HOME/.config/smrt-review"; secrets="$conf/secrets"; keyf="$secrets/openrouter.key"
umask 077; mkdir -p "$secrets" "$conf/apps"; chmod 700 "$conf" "$secrets" "$conf/apps"

# --- OpenRouter key ---------------------------------------------------------------------
ask=1
if [ -s "$keyf" ]; then
  if [ -t 0 ]; then read -rp "An OpenRouter key is already stored. Replace it? [y/N] " a; [ "$a" = y ] || ask=
  else ask=; fi                                        # piped and already stored: keep it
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
else
  echo "OpenRouter key: stored"
fi

# --- GitHub Apps: one config per App, e.g. apps/opencode.env, apps/claude.env ------------------
if [ -f "$conf/app.env" ] && [ ! -e "$conf/apps/opencode.env" ]; then   # the single-App layout
  mv "$conf/app.env" "$conf/apps/opencode.env"; echo "moved app.env to apps/opencode.env"
fi
found=
for env in "$conf"/apps/*.env; do
  [ -e "$env" ] || continue; found=1; name=$(basename "$env" .env)
  ( SMRT_APP_ID= SMRT_APP_KEY= SMRT_APP_SIGN_CMD=; . "$env"
    [ -n "$SMRT_APP_ID" ] || echo "$name: SMRT_APP_ID is missing" >&2
    if [ -n "$SMRT_APP_SIGN_CMD" ]; then
      bin=${SMRT_APP_SIGN_CMD%% *}
      command -v "$bin" >/dev/null || echo "$name: $bin isn't installed" >&2
      echo "$name App: id ${SMRT_APP_ID:-?}, signs with $bin (key held outside a file)"
    else
      if [ ! -f "$SMRT_APP_KEY" ]; then echo "$name: SMRT_APP_KEY doesn't point at a file" >&2
      elif [ "$(stat -c %a "$SMRT_APP_KEY")" != 600 ]; then echo "$name: chmod 600 $SMRT_APP_KEY" >&2; fi
      case $(readlink -f "${SMRT_APP_KEY:-x}") in "$(readlink -f "$secrets")"/*)
        echo "$name: move the App key out of $secrets, which containers can read" >&2 ;; esac
      echo "$name App: id ${SMRT_APP_ID:-?}, key file ${SMRT_APP_KEY/#$HOME/\~}"
    fi )
done
[ -n "$found" ] || {
  echo "No GitHub App configured yet. Create one (see PLAN.md, GitHub access), then write"
  echo "$conf/apps/opencode.env with SMRT_APP_ID and SMRT_APP_KEY (or SMRT_APP_SIGN_CMD)."; }
echo "Mint per repo, shortly before a session: scripts/host/mint_token.sh [--app NAME] owner/repo"

# --- Docker Desktop: it can bind-mount only the folders in its file sharing list ----------------
dd="$HOME/.docker/desktop/settings.json"
[ -f "$dd" ] || dd="$HOME/.docker/desktop/settings-store.json"
if [ -f "$dd" ]; then
  for d in tokens secrets; do
    jq -e --arg p "$conf/$d" '(.filesharingDirectories // .FilesharingDirectories // [])
        | any(. as $s | $p == $s or ($p | startswith($s + "/")))' "$dd" >/dev/null ||
      echo "Docker Desktop doesn't share $conf/$d: add it under Settings > Resources > File sharing (share tokens/ and secrets/, not $conf, so the App key stays out of Docker's VM)" >&2
  done
fi
