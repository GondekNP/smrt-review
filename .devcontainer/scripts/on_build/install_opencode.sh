#!/usr/bin/env bash
# OpenCode at a pinned version. Runs as the container user: it installs into ~/.opencode/bin.
set -euo pipefail
version=${1:?usage: install_opencode.sh <version>}

curl -fsSL https://opencode.ai/install | bash -s -- --version "$version" --no-modify-path
"$HOME/.opencode/bin/opencode" --version
