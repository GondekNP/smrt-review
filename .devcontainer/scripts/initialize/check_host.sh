#!/usr/bin/env bash
# Runs on the HOST before the container is built or started (initializeCommand). $1 = this
# checkout's folder name, which is also its token folder.
#
# Makes the folders the container mounts, and checks the container user suits the Docker in use.
# Docker Desktop on Linux maps your host user to root in containers: your files show up owned by
# root, and only container root can write them (its files land on the host as you). Native Docker
# Engine maps uids one to one, so there root would leave root-owned files in your checkout. Docker
# Desktop on macOS works either way. devcontainer.json reads DEVCONTAINER_USER from VS Code's
# environment; unset means root, for now, so Docker Desktop users set nothing.
set -euo pipefail
conf="$HOME/.config/smrt-review"
mkdir -p "$conf/tokens/${1:?usage: check_host.sh <checkout folder name>}" "$conf/secrets"

[ "$(uname -s)" = Linux ] || exit 0
os=$(docker info --format '{{.OperatingSystem}}' 2>/dev/null) || exit 0   # no Docker: VS Code will say
user=${DEVCONTAINER_USER:-root}
if [ "$os" = "Docker Desktop" ] && [ "$user" != root ]; then
  echo "Docker Desktop on Linux shows your files as owned by root inside containers, so $user can't" >&2
  echo "write this checkout. Unset DEVCONTAINER_USER (root is the default), log out and back in." >&2
  exit 1
fi
if [ "$os" != "Docker Desktop" ] && [ "$user" = root ]; then
  cat >&2 <<MSG
With this Docker ($os), container root is real root and would leave root-owned files in your
checkout. Run the container as vscode instead:

  echo 'export DEVCONTAINER_USER=vscode' >> ~/.profile

then log out and back in, so VS Code starts with it, and rebuild. See PLAN.md, Where it runs.
MSG
  exit 1
fi
