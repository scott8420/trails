#!/usr/bin/env bash
# Trails install.
#   ./install.sh               -> ~/.local            (no sudo)
#   ./install.sh --release   build an optimised copy in build-release/, install that
#   ./install.sh --system      -> /usr/local          (sudo if not writable)
#   ./install.sh --prefix DIR  -> DIR
#   --build                    -> run ./build.sh first
#   --no-helper                -> skip the privileged helper (no sudo at all
#                                 for a ~/.local install; actions on other
#                                 users' processes then say "not permitted")
# Installs: bin/trails, the .desktop, the scalable + symbolic hicolor icons,
# and share/trails/install-manifest.txt (what uninstall.sh removes, exactly).
# Plus, whatever the prefix, the helper (s006) -- always root-owned, so sudo:
#   /usr/local/libexec/trails/trails-helper
#   /usr/share/polkit-1/actions/io.github.scott8420.Trails.policy
#   /usr/local/share/trails/helper-manifest.txt
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# --release (see above) may go anywhere on the line: note it, drop it from the
# options the rest of this script reads.
RELEASE=0
BUILD_TREE=build
rel_args=()
for a in "$@"; do
    if [ "$a" = --release ]; then RELEASE=1; BUILD_TREE=build-release; else rel_args+=("$a"); fi
done
set -- ${rel_args[@]+"${rel_args[@]}"}

# A build-release/ made in another folder (the project moved) makes CMake refuse.
# It is only a build folder: start it fresh.
if [ "$RELEASE" = 1 ] && [ -f build-release/CMakeCache.txt ]; then
    was="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' build-release/CMakeCache.txt)"
    if [ "$(realpath -m "$was")" != "$(realpath .)" ]; then
        echo "build-release/ was made for $was -- starting it fresh"
        rm -rf build-release
    fi
fi

APP=trails
ID=io.github.scott8420.Trails
PREFIX="$HOME/.local"
DO_BUILD=0
DO_HELPER=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --system) PREFIX=/usr/local ;;
        --prefix) shift; PREFIX="${1:?--prefix needs a directory}" ;;
        --build)  DO_BUILD=1 ;;
        --no-helper) DO_HELPER=0 ;;
        -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "install.sh: unknown option '$1'" >&2; exit 2 ;;
    esac
    shift
done
PREFIX="${PREFIX%/}"

if [ "$RELEASE" = 1 ]; then
    [ "${SKIP_DEPS:-0}" = 1 ] || ./build.sh --deps
    cmake -S . -B build-release -DCMAKE_BUILD_TYPE=Release
    cmake --build build-release --target trails trails-helper -j"$(nproc)"
else
    (( DO_BUILD )) && ./build.sh
fi
[[ -x $BUILD_TREE/$APP ]] || { echo "install.sh: $BUILD_TREE/$APP not found -- run ./build.sh (or pass --build)" >&2; exit 1; }

# sudo only when the prefix isn't writable by us.
probe="$PREFIX"; while [[ ! -e "$probe" ]]; do probe="$(dirname "$probe")"; done
SUDO=""; [[ -w "$probe" ]] || SUDO=sudo

BIN="$PREFIX/bin"
APPS="$PREFIX/share/applications"
ICONS="$PREFIX/share/icons/hicolor"
SHARE="$PREFIX/share/$APP"
MANIFEST="$SHARE/install-manifest.txt"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
sed "s|@BINDIR@|$BIN|g" "data/$ID.desktop.in" > "$tmp/$ID.desktop"

files=()
put() {  # put MODE SRC DEST
    $SUDO install -Dm"$1" "$2" "$3"
    files+=("$3")
}
put 755 "$BUILD_TREE/$APP"                    "$BIN/$APP"
put 644 "$tmp/$ID.desktop"              "$APPS/$ID.desktop"
put 644 "data/$ID.svg"                  "$ICONS/scalable/apps/$ID.svg"
put 644 "data/$ID-symbolic.svg"         "$ICONS/symbolic/apps/$ID-symbolic.svg"

printf '%s\n' "${files[@]}" "$MANIFEST" > "$tmp/manifest"
$SUDO install -Dm644 "$tmp/manifest" "$MANIFEST"

command -v gtk-update-icon-cache   >/dev/null && $SUDO gtk-update-icon-cache -qtf "$ICONS" 2>/dev/null || true
command -v update-desktop-database >/dev/null && $SUDO update-desktop-database -q "$APPS" 2>/dev/null || true

echo "Installed Trails to $PREFIX"
printf '  %s\n' "${files[@]}"

# ── the privileged helper (s006) ─────────────────────────────────────────────
# pkexec will run it as root, so it must never live anywhere a user can write:
# it goes to /usr/local/libexec even for a ~/.local install. polkit only reads
# policies from /usr/share/polkit-1/actions. Trails refuses a helper that is
# not root-owned (src/Elevate.cpp).
if (( DO_HELPER )); then
    [[ -x $BUILD_TREE/trails-helper ]] || { echo "install.sh: $BUILD_TREE/trails-helper not found -- run ./build.sh" >&2; exit 1; }
    HSUDO=""; [[ $EUID -eq 0 ]] || HSUDO=sudo
    HELPER=/usr/local/libexec/trails/trails-helper
    POLICY=/usr/share/polkit-1/actions/$ID.policy
    HMAN=/usr/local/share/trails/helper-manifest.txt
    echo "Installing the privileged helper (root-owned; may ask for your password):"
    sed "s|@HELPER@|$HELPER|g" "data/$ID.policy.in" > "$tmp/$ID.policy"
    printf '%s\n' "$HELPER" "$POLICY" "$HMAN" > "$tmp/helper-manifest"
    $HSUDO install -Dm755 -o root -g root "$BUILD_TREE/trails-helper" "$HELPER"
    $HSUDO install -Dm644 -o root -g root "$tmp/$ID.policy"     "$POLICY"
    $HSUDO install -Dm644 -o root -g root "$tmp/helper-manifest" "$HMAN"
    printf '  %s\n' "$HELPER" "$POLICY" "$HMAN"
fi
[[ ":$PATH:" == *":$BIN:"* ]] || echo "Note: $BIN is not on your PATH."
