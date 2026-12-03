# lib/bot.sh: GitHub as the smrt App. Sourced by run.sh and the bin/ scripts.
# Tokens are minted on the host (scripts/host/mint_token.sh) into a folder the dev container
# mounts read-only. Your own git and gh logins are never used, and never changed.
tokens=${SMRT_TOKEN_DIR:-$HOME/.config/smrt-review/tokens}
# What the environment may carry that nothing in smrt should lean on: tokens, and VS Code's git
# askpass hooks, which can answer for your own GitHub login.
no_creds=(-u GH_TOKEN -u GITHUB_TOKEN -u GIT_ASKPASS -u SSH_ASKPASS -u VSCODE_GIT_IPC_HANDLE)

bot_token() {                                          # $1 = read | write; fails if missing or expiring
  [ -s "$tokens/$1" ] || { echo "no $1 token in $tokens: run scripts/host/mint_token.sh on the host" >&2; return 1; }
  local app; app=$(cat "$tokens/app" 2>/dev/null || true)  # attribution: smrt-* runs OpenCode
  [ -z "$app" ] || [ "$app" = "${SMRT_APP:-opencode}" ] ||
    { echo "the tokens in $tokens are for the $app App; mint with --app ${SMRT_APP:-opencode}" >&2; return 1; }
  jq -en --arg e "$(cat "$tokens/expires")" '$e | fromdateiso8601 > now + 300' >/dev/null ||
    { echo "the tokens in $tokens expire at $(cat "$tokens/expires"): mint new ones on the host" >&2; return 1; }
  cat "$tokens/$1"; }

bot_gh() { local t; t=$(bot_token "$1") || return 1; GH_TOKEN=$t gh "${@:2}"; }

bot_git() {                                            # git as the App: its token, its identity
  local t; t=$(bot_token "$1") || return 1
  env "${no_creds[@]}" SMRT_GIT_TOKEN=$t GIT_TERMINAL_PROMPT=0 git \
    -c credential.helper= \
    -c credential.helper='!f() { if [ "$1" = get ]; then echo "password=$SMRT_GIT_TOKEN"; fi; }; f' \
    -c user.name="${SMRT_BOT_NAME:-$(cat "$tokens/name")}" \
    -c user.email="${SMRT_BOT_EMAIL:-$(cat "$tokens/email")}" "${@:2}"; }

bot_url() {                                            # a GitHub remote as https, with the App's user
  git remote get-url "$1" |                            # name in it: no SSH key, no insteadOf rewrite
    sed -E 's#^(git@|ssh://git@|https://([^@/]*@)?)github\.com[:/]#https://x-access-token@github.com/#'; }
