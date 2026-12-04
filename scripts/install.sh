#!/usr/bin/env bash
# install.sh [--read-only]: install smrt-review for the current user. Links bin/ into
# ~/.local/bin and builds the lenses into OpenCode's agent folder ($XDG_CONFIG_HOME/opencode/agent).
# --read-only builds lenses that never run the repo's tests (the standalone image). OpenCode
# itself comes from install_opencode.sh, at image build time. Re-run after adding a command,
# editing a lens or updating the vendored prompts.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
sub=vendor/claude-plugins-official                     # the vendored upstream prompts
if [ -z "$(ls -A "$src/$sub" 2>/dev/null)" ]; then git -C "$src" submodule update --init --depth 1; fi
mkdir -p "$HOME/.local/bin"
for f in "$src"/bin/*; do if [ -e "$f" ]; then ln -sf "$f" "$HOME/.local/bin/"; fi; done
"$src/scripts/build_agents.sh" "$@"
echo "linked: $(ls "$HOME/.local/bin" | tr '\n' ' ')"
