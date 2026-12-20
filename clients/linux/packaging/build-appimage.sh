#!/usr/bin/env bash
# Build Skyfell-x86_64.AppImage: the Linux client plus the brain on a
# standalone CPython, in one file. Builds only; never uploads or publishes.
#
#   clients/linux/packaging/build-appimage.sh [--no-pipewire] [--gnu]
#
# Linux x86_64 only. Needs: cargo (pinned toolchain), libpipewire-0.3-dev and
# clang (unless --no-pipewire), curl, sha256sum, tar, file. Every download is
# pinned and checked against its SHA-256 before use; the brain's Python
# dependencies are the exact pins in pyproject.toml, wheels only.
#
# The client is built as a static musl binary by default, so the AppImage runs
# on any distribution regardless of its glibc: Ubuntu 20.04 (glibc 2.31),
# older LTS releases and rolling ones alike. Every Rust dependency of the
# Linux client is pure Rust, so this needs only the rustup target
# (self-contained linking, no musl-gcc). PipeWire's C library cannot link
# statically, so a static build ships without Wayland capture; pass --gnu for
# a pipewire-enabled build against the host glibc. X11 desktops (the default
# on Ubuntu 20.04) are unaffected: X11 capture is always compiled in.
#
# Output: .scratch/appimage/Skyfell-x86_64.AppImage
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
OUT="$ROOT/.scratch/appimage"
CACHE="$OUT/cache"
APPDIR="$OUT/Skyfell.AppDir"
FEATURES="--features pipewire"
STATIC="--target x86_64-unknown-linux-musl"
for arg in "$@"; do
  case "$arg" in
    --no-pipewire) FEATURES="" ;;
    --gnu) STATIC="" ;;
  esac
done
# A static musl build has no C toolchain for PipeWire: drop the feature.
[ -n "$STATIC" ] && FEATURES=""

if [ "$(uname -s)-$(uname -m)" != "Linux-x86_64" ]; then
  echo "build-appimage.sh runs on Linux x86_64 only" >&2
  exit 2
fi

# name|url|sha256
PYTHON="cpython-3.12.16+20261124-x86_64-unknown-linux-gnu-install_only.tar.gz|https://github.com/astral-sh/python-build-standalone/releases/download/20261124/cpython-3.12.16%2B20261124-x86_64-unknown-linux-gnu-install_only.tar.gz|6774c7f49ee21c1723f7ac91961a5bf9f3ee3ae6e4d82ff58bd358958b546461"
TOOL="appimagetool-1.9.1-x86_64.AppImage|https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage|ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
RUNTIME="runtime-20251108-x86_64|https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64|2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"

fetch() { # spec -> prints the verified local path
  local name url sum
  IFS='|' read -r name url sum <<<"$1"
  mkdir -p "$CACHE"
  if [ ! -f "$CACHE/$name" ]; then
    curl --fail --location --proto '=https' --silent --show-error -o "$CACHE/$name.part" "$url"
    mv "$CACHE/$name.part" "$CACHE/$name"
  fi
  if ! echo "$sum  $CACHE/$name" | sha256sum --check --status; then
    echo "checksum mismatch for $name; deleting it" >&2
    rm -f "$CACHE/$name"
    exit 1
  fi
  echo "$CACHE/$name"
}

echo "1/6 client (release$( [ -n "$STATIC" ] && echo ', static musl')$( [ -n "$FEATURES" ] && echo ', pipewire'))"
# No build machine paths in the binary (panic locations, debug strings):
# the repo, the cargo home and the home directory are remapped. Whichever
# mapping wins for a path under both, neither real prefix stays.
CARGO_HOME_DIR=${CARGO_HOME:-$HOME/.cargo}
export RUSTFLAGS="--remap-path-prefix=$HOME=/build-home --remap-path-prefix=$CARGO_HOME_DIR=/cargo --remap-path-prefix=$ROOT=/skyfell"
# Its own target dir: other RUSTFLAGS would rebuild the normal one.
export CARGO_TARGET_DIR="$OUT/target"
# shellcheck disable=SC2086
cargo build --locked --release --manifest-path "$ROOT/clients/Cargo.toml" -p skyfell-linux $STATIC $FEATURES

echo "2/6 AppDir"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin"
BIN_DIR="$CARGO_TARGET_DIR/release"
[ -n "$STATIC" ] && BIN_DIR="$CARGO_TARGET_DIR/x86_64-unknown-linux-musl/release"
install -m 0755 "$BIN_DIR/skyfell-linux" "$APPDIR/usr/bin/skyfell-linux"
install -m 0755 "$ROOT/clients/linux/packaging/AppRun" "$APPDIR/AppRun"
install -m 0644 "$ROOT/clients/linux/packaging/skyfell.desktop" "$APPDIR/skyfell.desktop"
install -m 0644 "$ROOT/clients/linux/packaging/skyfell.svg" "$APPDIR/skyfell.svg"
if [ -n "$FEATURES" ]; then
  # AppRun checks for the host's libpipewire before it starts the client
  # and prints the install command when it is missing.
  mkdir -p "$APPDIR/usr/share/skyfell"
  : >"$APPDIR/usr/share/skyfell/needs-libpipewire"
fi

echo "3/6 standalone CPython"
tar -xzf "$(fetch "$PYTHON")" -C "$APPDIR"   # extracts python/

echo "4/6 brain and its pinned dependencies (wheels only)"
# Wheels are picked for manylinux_2_28 (glibc 2.28) and older, not for this
# build machine's glibc: a wheel selected for a newer glibc would not load on
# Ubuntu 20.04 (2.31). Everything pinned ships a 2_28 wheel or older, so the
# pinned versions in pyproject.toml are unchanged.
WHEELS="$OUT/wheels"
rm -rf "$WHEELS"
mkdir -p "$WHEELS"
# Our own wheel first: pure Python, built here from this checkout.
"$APPDIR/python/bin/python3" -I -m pip wheel --no-deps --disable-pip-version-check \
  --no-cache-dir --wheel-dir "$WHEELS" "$ROOT" >/dev/null
# Then every pinned dependency, selected for the oldest platform we support.
"$APPDIR/python/bin/python3" -I -m pip download --disable-pip-version-check \
  --no-cache-dir --only-binary ':all:' \
  --platform manylinux_2_28_x86_64 --platform manylinux2014_x86_64 --platform manylinux_2_17_x86_64 \
  -d "$WHEELS" "$WHEELS"/skyfell-*.whl >/dev/null
"$APPDIR/python/bin/python3" -I -m pip install --disable-pip-version-check --no-cache-dir --no-compile \
  --only-binary ':all:' --no-index --find-links "$WHEELS" "$WHEELS"/skyfell-*.whl >/dev/null
# No microphone package, no tests, no caches in the image.
find "$APPDIR/python" -name '__pycache__' -type d -prune -exec rm -rf {} +
# pip records where a local project came from (direct_url.json holds the
# checkout's file:// URL). Drop it, and its line in RECORD.
for f in "$APPDIR"/python/lib/python3*/site-packages/*.dist-info/direct_url.json; do
  [ -e "$f" ] || continue
  dist=$(dirname "$f")
  rm -f "$f"
  sed -i "\#^$(basename "$dist")/direct_url.json,#d" "$dist/RECORD"
done

echo "5/6 no build machine paths in what we ship"
SITE=$(echo "$APPDIR"/python/lib/python3*/site-packages)
OURS=("$APPDIR/usr" "$APPDIR/AppRun" "$APPDIR/skyfell.desktop" "$SITE/skyfell" "$SITE"/skyfell-*.dist-info)
LEAKS=$(grep -rlF --binary-files=text -e "$HOME" -e "$ROOT" "${OURS[@]}" || true)
if [ -n "$LEAKS" ]; then
  echo "build machine paths found in:" >&2
  echo "$LEAKS" >&2
  exit 1
fi
echo "clean: no $HOME or $ROOT in the client, the brain or its metadata"

echo "6/6 AppImage"
TOOL_PATH=$(fetch "$TOOL")
RUNTIME_PATH=$(fetch "$RUNTIME")
chmod +x "$TOOL_PATH"
# --appimage-extract-and-run: no FUSE needed on build machines.
ARCH=x86_64 "$TOOL_PATH" --appimage-extract-and-run --runtime-file "$RUNTIME_PATH" --no-appstream \
  "$APPDIR" "$OUT/Skyfell-x86_64.AppImage"
sha256sum "$OUT/Skyfell-x86_64.AppImage"
echo "built $OUT/Skyfell-x86_64.AppImage (not published)"
