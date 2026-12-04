#!/usr/bin/env bash
# Dev-mode install of this repo into its own container: link bin/ onto the PATH, and build the
# agents into OpenCode's global agent folder. Re-run it after adding a command, editing an agent
# or updating the vendored prompts. (Other repos' containers clone a pinned tag of smrt-review
# at build time instead; see "Installing lenses is the dev container's job" in the design doc.)
set -euo pipefail
src=$(cd "$(dirname "$0")/../../.." && pwd)

# The checkout must be writable by this user. With Docker Desktop on Linux it isn't: your files
# show up owned by root in here. Say so, instead of failing later on "could not lock config file".
if [ ! -w "$src/.git" ]; then
  echo "post-create: $(id -un) can't write to $src/.git (owned by $(stat -c %U "$src/.git") in here)." >&2
  echo "Docker Desktop on Linux maps your files to root in containers; see PLAN.md, Where it runs." >&2
  exit 1
fi
sub=vendor/claude-plugins-official                     # the vendored upstream prompts
[ -e "$src/$sub/.git" ] || git -C "$src" submodule update --init --depth 1
mkdir -p "$HOME/.local/bin"
for f in "$src"/bin/*; do if [ -e "$f" ]; then ln -sf "$f" "$HOME/.local/bin/"; fi; done
"$src/scripts/build_agents.sh"
echo "linked: $(ls "$HOME/.local/bin" | tr '\n' ' ')"
