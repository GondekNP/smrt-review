#!/usr/bin/env bash
# Dev-mode install of this repo into its own container: link bin/ onto the PATH, and build the
# agents into OpenCode's global agent folder. Re-run it after adding a command, editing an agent
# or updating the vendored prompts. (Other repos' containers clone a pinned tag of smrt-review
# at build time instead; see "Installing lenses is the dev container's job" in the design doc.)
set -euo pipefail
src=$(cd "$(dirname "$0")/../../.." && pwd)

git -C "$src" submodule update --init --depth 1       # the vendored upstream prompts
mkdir -p "$HOME/.local/bin"
for f in "$src"/bin/*; do if [ -e "$f" ]; then ln -sf "$f" "$HOME/.local/bin/"; fi; done
"$src/scripts/build_agents.sh"
echo "linked: $(ls "$HOME/.local/bin" | tr '\n' ' ')"
