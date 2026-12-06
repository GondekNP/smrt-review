#!/usr/bin/env bash
# Dev-mode install of this repo into its own container, from the checkout: scripts/install.sh
# (bin/ on the PATH, lenses built, tests allowed). Other repos' containers run the same script
# from a pinned clone of smrt-review at build time.
set -euo pipefail
src=$(cd "$(dirname "$0")/../../.." && pwd)

# The checkout must be writable by this user. With Docker Desktop on Linux it isn't: your files
# show up owned by root in here. Say so, instead of failing later on "could not lock config file".
if [ ! -w "$src/.git" ]; then
  echo "post-create: $(id -un) can't write to $src/.git (owned by $(stat -c %U "$src/.git") in here)." >&2
  echo "Docker Desktop on Linux maps your files to root in containers; see PLAN.md, Where it runs." >&2
  exit 1
fi
"$src/scripts/install.sh" --nvim                 # with the review UI, smrt-nvim
