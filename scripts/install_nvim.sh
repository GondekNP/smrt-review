#!/usr/bin/env bash
# install_nvim.sh: the review UI, for the current user, in any Linux container or machine. Needs
# curl, tar and git; installs nothing system-wide and no root. Installs, pinned in nvim.lock:
#   Neovim, as `smrt-nvim` (its own config, NVIM_APPNAME=smrt-nvim: your own Neovim, if any,
#   is untouched), the config in this repo's nvim/ (linked, so edits show up at once),
#   basedpyright (Python language server, brings its own Node), debugpy (for nvim-dap), the
#   tree-sitter Python grammar (neotest finds tests with it; compiled with zig from PyPI, so no C
#   compiler is needed), and the plugins listed in nvim.lock. Everything goes under
#   $SMRT_NVIM_HOME (~/.local/share/smrt-nvim-tools) and Neovim's own data folder for smrt-nvim
#   (~/.local/share/smrt-nvim), plus the smrt-nvim command in ~/.local/bin.
# Re-running is safe; it skips what's already at the pinned version.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
lock="$src/scripts/nvim.lock"
home=${SMRT_NVIM_HOME:-$HOME/.local/share/smrt-nvim-tools}
data=${XDG_DATA_HOME:-$HOME/.local/share}/smrt-nvim          # Neovim's data dir for this app
conf=${XDG_CONFIG_HOME:-$HOME/.config}/smrt-nvim
case $(uname -m) in x86_64|amd64) arch=x86_64 ;; aarch64|arm64) arch=aarch64 ;;
  *) echo "install_nvim.sh: unsupported architecture $(uname -m)" >&2; exit 1 ;; esac
pin() { awk -v t="$1" -v a="$arch" '$1 == t && ($3 == a || t == "pypi") { print; exit }' "$lock"; }
pypi() { awk -v n="$1" '$1 == "pypi" && $2 == n { print $3 }' "$lock"; }
mkdir -p "$home/bin" "$HOME/.local/bin"

fetch() {                                              # url sha256 dest: download and verify
  local tmp; tmp=$(mktemp "$home/.dl.XXXX")
  curl -fsSL "$1" -o "$tmp"
  echo "$2  $tmp" | sha256sum -c --quiet - || { rm -f "$tmp"; echo "checksum mismatch: $1" >&2; exit 1; }
  mv "$tmp" "$3"; }

# Neovim
read -r _ nv _ nsum <<<"$(pin nvim)"
if [ "$("$home/nvim/bin/nvim" --version 2>/dev/null | head -1)" != "NVIM v$nv" ]; then
  na=$([ "$arch" = x86_64 ] && echo x86_64 || echo arm64)
  fetch "https://github.com/neovim/neovim/releases/download/v$nv/nvim-linux-$na.tar.gz" "$nsum" "$home/nvim.tar.gz"
  rm -rf "$home/nvim"; mkdir -p "$home/nvim"
  tar -xzf "$home/nvim.tar.gz" -C "$home/nvim" --strip-components 1; rm "$home/nvim.tar.gz"
fi

# uv, only to install the Python tools below into their own environments
read -r _ uvv _ usum <<<"$(pin uv)"
if [ "$("$home/bin/uv" --version 2>/dev/null | awk '{print $2}')" != "$uvv" ]; then
  fetch "https://github.com/astral-sh/uv/releases/download/$uvv/uv-$arch-unknown-linux-musl.tar.gz" "$usum" "$home/uv.tar.gz"
  tar -xzf "$home/uv.tar.gz" -C "$home/bin" --strip-components 1 "uv-$arch-unknown-linux-musl/uv"
  rm "$home/uv.tar.gz"
fi
rm -rf "$home/cache"                     # no download cache: it only grows, and nothing reuses it
export UV_NO_CACHE=1 UV_PYTHON_INSTALL_DIR="$home/python" UV_TOOL_DIR="$home/tools" \
       UV_TOOL_BIN_DIR="$home/bin" UV_NO_CONFIG=1
"$home/bin/uv" tool install -q "basedpyright==$(pypi basedpyright)"
[ -x "$home/debugpy/bin/python" ] || "$home/bin/uv" venv -q "$home/debugpy"
"$home/bin/uv" pip install -q --python "$home/debugpy/bin/python" "debugpy==$(pypi debugpy)"

# The Python grammar for tree-sitter, where Neovim finds parsers (site/parser/). Compiled with zig,
# from PyPI into a throwaway environment, as there's often no C compiler in a dev container.
read -r _ _ gv gsum <<<"$(awk '$1 == "grammar" && $2 == "python" { print; exit }' "$lock")"
parser="$data/site/parser/python.so"
if [ "$(cat "$parser.version" 2>/dev/null)" != "$gv" ]; then
  tmp=$(mktemp -d "$home/.grammar.XXXX")
  fetch "https://github.com/tree-sitter/tree-sitter-python/archive/refs/tags/v$gv.tar.gz" "$gsum" "$tmp/src.tar.gz"
  tar -xzf "$tmp/src.tar.gz" -C "$tmp" --strip-components 1
  "$home/bin/uv" venv -q "$tmp/zig"
  "$home/bin/uv" pip install -q --python "$tmp/zig/bin/python" "ziglang==$(pypi ziglang)"
  mkdir -p "$(dirname "$parser")"
  ZIG_GLOBAL_CACHE_DIR="$tmp/cache" ZIG_LOCAL_CACHE_DIR="$tmp/cache" "$tmp/zig/bin/python" -m ziglang cc \
    -shared -fPIC -O2 -I "$tmp/src" "$tmp/src/parser.c" "$tmp/src/scanner.c" -o "$parser"
  echo "$gv" > "$parser.version"; rm -rf "$tmp"
fi

# Plugins, at pinned commits, where Neovim loads them by itself (its packpath)
awk '$1 == "plugin" { print $2, $3, $4 }' "$lock" | while read -r name url commit; do
  dir="$data/site/pack/smrt/start/$name"
  [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ] && continue
  rm -rf "$dir"; mkdir -p "$dir"
  git -C "$dir" init -q && git -C "$dir" fetch -q --depth 1 "$url" "$commit" && git -C "$dir" checkout -q FETCH_HEAD
done

# The config: this repo's nvim/, linked. And the command.
mkdir -p "$(dirname "$conf")"
if [ -e "$conf" ] && [ ! -L "$conf" ]; then echo "$conf exists and isn't our link; leaving it" >&2
else ln -sfn "$src/nvim" "$conf"; fi
cat > "$HOME/.local/bin/smrt-nvim" <<WRAP
#!/usr/bin/env bash
# The review UI: Neovim with smrt-review's config. See QUICKSTART.md.
export NVIM_APPNAME=smrt-nvim SMRT_NVIM_HOME="$home"
exec "$home/nvim/bin/nvim" "\$@"
WRAP
chmod +x "$HOME/.local/bin/smrt-nvim"
echo "smrt-nvim: Neovim $nv, basedpyright $(pypi basedpyright), debugpy $(pypi debugpy) in $home" >&2
