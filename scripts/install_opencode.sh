#!/usr/bin/env bash
# install_opencode.sh [version]: OpenCode at the pinned version (scripts/opencode.version), into
# ~/.opencode/bin of whoever runs it. Used by this repo's dev container and the standalone image.
set -euo pipefail
version=${1:-$(cat "$(dirname "$0")/opencode.version")}
curl -fsSL https://opencode.ai/install | bash -s -- --version "$version" --no-modify-path
"$HOME/.opencode/bin/opencode" --version
