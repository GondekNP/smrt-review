#!/usr/bin/env bash
# build_agents.sh [--read-only] [dest]: assemble agents/*.md into OpenCode agent files in dest
# (default: OpenCode's global agent folder). --read-only drops every line tagged "# runs tests"
# (the shell rules that let a lens run the repo's tests), for the standalone image, which never
# runs the PR's code. A line "@include <path>" (relative to this repo) is replaced
# by that file, minus its YAML frontmatter. OpenCode 1.18 doesn't expand {file:...} inside agent
# markdown (only in opencode.json), so the expansion happens here, once, at install time.
# Re-run it after editing an agent or updating the vendored prompts.
set -euo pipefail
src=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
ro=; if [ "${1:-}" = --read-only ]; then ro=1; shift; fi
dest=${1:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode/agent}
mkdir -p "$dest"

body() { awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
              fm && /^---[[:space:]]*$/ { fm = 0; next }
              !fm' "$1"; }

for f in "$src"/agents/*.md; do
  out="$dest/$(basename "$f")"; tmp=$(mktemp "$dest/.build.XXXX")
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      "@include "*)
        inc="$src/${line#@include }"
        [ -f "$inc" ] || { echo "$f: $inc is missing (git submodule update --init?)" >&2
                           rm -f "$tmp"; exit 1; }
        body "$inc" ;;
      *"# runs tests") [ -n "$ro" ] || printf '%s\n' "$line" ;;
      *) printf '%s\n' "$line" ;;
    esac
  done < "$f" > "$tmp"
  mv -f "$tmp" "$out"                                  # also replaces a symlink from an older install
  echo "built $out"
done
