#!/bin/bash
# Adds windowed mode, the launch window and scanlines to Shandalar.app (made for 1.1.5).
# Needs Apple's command line tools (xcode-select --install). Quit Shandalar first.
# Usage: install.sh /path/to/Shandalar.app
#        install.sh --undo /path/to/Shandalar.app
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
undo=no
if [ "${1:-}" = --undo ]; then undo=yes; shift; fi
app=${1:?usage: install.sh [--undo] /path/to/Shandalar.app}
app=${app%/}
runtime="$app/Contents/Resources/Runtime"
[ -f "$runtime/launch-runtime" ] || { echo "Not a Shandalar.app: $app" >&2; exit 1; }
if pgrep -f "Shandalar.app/Contents" > /dev/null; then echo "Quit Shandalar first." >&2; exit 1; fi

scripts="display-choice.sh display-choice.js set-game-size.pl"
files="$scripts ShandalarWindowed.dylib ShandalarScanlines.dylib"
if [ $undo = yes ]; then
  [ -f "$runtime/launch-runtime.original" ] || { echo "Nothing to undo." >&2; exit 1; }
  image="$HOME/Library/Application Support/Shandalar Basic/RuntimeState/system.img"
  # Back to the wrapper's own screen size, which full screen expects.
  if [ -f "$image" ]; then perl "$here/set-game-size.pl" "$image" 1024x768; fi
  mv "$runtime/launch-runtime.original" "$runtime/launch-runtime"
  for f in $files; do rm -f "$runtime/$f"; done
else
  build=$(mktemp -d)
  trap 'rm -rf "$build"' EXIT
  flags=(-std=c++17 -O2 -Wall -Wextra -dynamiclib)
  flags+=(-arch arm64 -arch x86_64 -mmacosx-version-min=10.15)
  clang++ "${flags[@]}" -framework ApplicationServices \
    -o "$build/ShandalarWindowed.dylib" "$here/ShandalarWindowed.cc"
  clang++ "${flags[@]}" -framework Metal -framework Foundation \
    -o "$build/ShandalarScanlines.dylib" "$here/ShandalarScanlines.mm"
  for f in $scripts; do cp "$here/$f" "$build/$f"; done
  # Always patch the wrapper's own script, so installing again also works.
  original="$runtime/launch-runtime.original"
  [ -f "$original" ] || original="$runtime/launch-runtime"
  cp "$original" "$build/launch-runtime.original"
  patch -s -o "$build/launch-runtime" "$build/launch-runtime.original" "$here/launch-runtime.patch"
  chmod +x "$build/launch-runtime"
  for f in $files launch-runtime.original launch-runtime; do cp "$build/$f" "$runtime/$f"; done
fi
codesign --force --deep -s - "$app" 2> /dev/null
codesign --verify --deep "$app"
echo "Done."
