#!/usr/bin/env bash
# install.sh [--read-only] [--nvim]: install smrt-review for the current user. Links bin/ into
# ~/.local/bin and builds the lenses into OpenCode's agent folder ($XDG_CONFIG_HOME/opencode/agent).
# --read-only builds lenses that never run the repo's tests (the standalone image). --nvim also
# installs the review UI, smrt-nvim (scripts/install_nvim.sh). OpenCode
# itself comes from install_opencode.sh, at image build time. Re-run after adding a command,
# editing a lens or updating the vendored prompts.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
sub=vendor/claude-plugins-official                     # the vendored upstream prompts
if [ -z "$(ls -A "$src/$sub" 2>/dev/null)" ]; then git -C "$src" submodule update --init --depth 1; fi
mkdir -p "$HOME/.local/bin"
for f in "$src"/bin/*; do if [ -e "$f" ]; then ln -sf "$f" "$HOME/.local/bin/"; fi; done
ro=() nvim=
for a in "$@"; do case $a in --read-only) ro=(--read-only) ;; --nvim) nvim=1 ;;
  *) echo "usage: install.sh [--read-only] [--nvim]" >&2; exit 2 ;; esac; done
"$src/scripts/build_agents.sh" ${ro[@]+"${ro[@]}"}
if [ -n "$nvim" ]; then "$src/scripts/install_nvim.sh"; fi
echo "linked: $(ls "$HOME/.local/bin" | tr '\n' ' ')"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;;
  *) echo "add ~/.local/bin to your PATH: export PATH=\"\$HOME/.local/bin:\$PATH\"" >&2 ;; esac
