# lib/run.sh: shared by review.sh and test.sh (and later implement.sh). Sourced, not run.
# The caller sets model and pr before sourcing, then sha, lens, agent, run and files.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/bot.sh"             # bot_token, bot_gh, bot_git, bot_url
root=$(git rev-parse --show-toplevel)
out=${SMRT_OUT:-$root/smrt-design/reviews}; mkdir -p "$out"   # absolute: we cd away below
jsonl="$out/pr-$pr.jsonl"; touch "$jsonl"
name=${model##*/}                                      # z-ai/glm-5.2 -> glm-5.2
deps=(node_modules .venv)                              # untracked deps the tests need
in=$(mktemp -d "${TMPDIR:-/tmp}/smrt-in.XXXX"); trap 'rm -rf "$in"' EXIT
raw() { echo "$out/pr-$pr.$run.raw"; }

usage() {                                              # summed from OpenCode's step-finish events
  [ -s "$(raw)" ] || { echo null; return; }
  jq -cR 'fromjson? | .part? // empty | select(.type? == "step-finish")' "$(raw)" | jq -cs '
    if length == 0 then null else
      {cost: (map(.cost // 0) | add),
       tokens: {input: (map(.tokens.input // 0) | add), output: (map(.tokens.output // 0) | add),
                reasoning: (map(.tokens.reasoning // 0) | add),
                cache_read: (map(.tokens.cache.read // 0) | add),
                cache_write: (map(.tokens.cache.write // 0) | add)}} end'; }

stamp='{run: $r, model: $m, model_slug: $slug, lens: $l, sha: $s,
        source: {name: "opencode/\($m)"}, run_at: (now | todate)}'
log() {                                                # error record; id ends in -err-<attempt>
  n=$(jq -n --arg r "$run" '[inputs | select(.run == $r and .error)] | length + 1' "$jsonl")
  jq -cn --arg e "$1" --arg n "$n" --arg r "$run" --arg m "$name" --arg slug "$model" --arg l "$lens" \
         --arg s "$sha" --argjson u "$(usage)" \
    "{id: \"\(\$r)-err-\(\$n)\", error: \$e} + $stamp + (if \$u then {usage: \$u} else {} end)" >> "$jsonl"; }

skip_if_done() {                                       # idempotent: any non-error line means done
  if jq -se --arg r "$run" 'any(.[]; .run == $r and (.error | not))' "$jsonl" >/dev/null; then
    echo "skip $run: already done" >&2; exit 0; fi; }
need_agent() {
  local f="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/agent/$agent.md"
  [ -f "$f" ] || { log "agent not installed: $f (rebuild the dev container?)"; exit 1; }; }
need_key() {                                           # $OPENROUTER_API_KEY (CI), else the host's file
  local f="${SMRT_SECRETS_DIR:-$HOME/.config/smrt-review/secrets}/openrouter.key"
  if [ -n "${OPENROUTER_API_KEY:-}" ]; then key=$OPENROUTER_API_KEY
  elif [ -s "$f" ]; then key=$(< "$f")
  else log "no OpenRouter key: run scripts/host/setup.sh on the host, or set OPENROUTER_API_KEY"; exit 1; fi; }

worktree() {                                           # scratch copy at $1; removed on any exit
  wt=$(mktemp -d "${TMPDIR:-/tmp}/smrt-wt.XXXX")
  git worktree add -q --detach "$wt" "$1"
  trap 'git -C "$root" worktree remove --force "$wt"; rm -rf "$in"' EXIT
  for d in "${deps[@]}"; do if [ -e "$root/$d" ]; then ln -s "$root/$d" "$wt/$d"; fi; done; }

inputs=.smrt-in                                       # the run's inputs, inside the worktree
opencode_run() {                                       # $1 = the prompt; attaches ${files[@]}
  # Copied into the worktree, not attached from $out: an attachment longer than a read is
  # truncated, and the lens pages through the rest with read, which can't leave the worktree
  # (external_directory: deny). changed_files ignores this folder.
  local attach=(); mkdir -p "$wt/$inputs"
  for f in "${files[@]}"; do cp "$f" "$wt/$inputs/"; attach+=(--file "$wt/$inputs/$(basename "$f")"); done
  # The prompt goes before --file: --file takes several values, so a prompt after it is read
  # as one more file ("File not found: <prompt>").
  # The OpenRouter key goes to OpenCode alone, and never through argv. No GitHub token in its
  # environment, so it can't use one by habit. Not isolation: see below.
  # The scratch tree is the PR's code, so OpenCode must not load its config: a PR's
  # .opencode/agent/<our agent>.md replaces our prompt and loosens our permissions (checked on
  # 1.18.28). OPENCODE_DISABLE_PROJECT_CONFIG skips the project's opencode.json and .opencode/ (and,
  # per the docs, AGENTS.md; the lens still reads it as data); OPENCODE_DISABLE_CLAUDE_CODE skips
  # ~/.claude's CLAUDE.md and skills, which belong to your Claude Code, not to this lens.
  (cd "$wt" && export OPENROUTER_API_KEY="$key" && exec env "${no_creds[@]}" \
    OPENCODE_DISABLE_PROJECT_CONFIG=1 OPENCODE_DISABLE_CLAUDE_CODE=1 \
    opencode run --format json --agent "$agent" -m "openrouter/$model" "$1" "${attach[@]}") \
    > "$(raw)" || { local rc=$? why                   # an API refusal says why, e.g. a data policy
    why=$(jq -rR 'fromjson? | select(.type? == "error") | .error.data.message // .error.name // empty
          | gsub("\\s+"; " ")' "$(raw)" | head -1 | cut -c1-400)
    log "opencode exited $rc${why:+: $why}; see $(basename "$(raw)")"; exit 1; }; }

changed_files() {                                      # everything the run changed, new files included
  git -C "$wt" add -A -- . "${deps[@]/#/:!}" ":!$inputs"  # dep symlinks excluded: node_modules/ in
  git -C "$wt" diff --cached --name-only; }            # .gitignore doesn't match a symlink

collect() {                                            # the model's JSON objects -> $found
  # One per line, as the contract asks. Models also copy the contract's wrapped example, so an
  # object may run over several lines: it starts at a line beginning with "{" and ends where the
  # lines so far parse. Prose around them is dropped.
  found=$(jq -rR 'fromjson? | .part? // empty | select(.type? == "text") | .text // empty' "$(raw)" \
          | jq -cnR 'reduce inputs as $l ({buf: null, out: []};
              ($l | try fromjson catch null) as $one | ($l | test("^\\{")) as $starts
              | if ($one | type) == "object" and (.buf == null or $starts)
                then .out += [$one] | .buf = null
              elif $starts then .buf = $l
              elif .buf then .buf += "\n" + $l | (.buf | try fromjson catch null) as $o
                | if ($o | type) == "object" then .out += [$o] | .buf = null else . end
              else . end) | .out[]')
  [ -n "$found" ] || { log "no parseable JSON in model output; see $(basename "$(raw)")"; exit 1; }; }

append() {                                             # stamp $found (plus $1, a JSON object) into the JSONL
  local x=${1:-}; [ -n "$x" ] || x='{}'
  printf '%s\n' "$found" \
  | jq -cs --arg r "$run" --arg m "$name" --arg slug "$model" --arg l "$lens" --arg s "$sha" \
           --arg wt "$wt/" --argjson x "$x" --argjson u "$(usage)" "
      map(walk(if type == \"string\" then split(\$wt) | join(\"\") else . end))  # worktree -> repo paths
      | to_entries[] | .value + \$x + {id: \"\(\$r)-\(.key + 1)\"} + $stamp
        + (if .key == 0 and \$u then {usage: \$u} else {} end)" >> "$jsonl"; }
