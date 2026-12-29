#!/bin/bash
# Builds and signs build/Bivouac.app. --install also copies it to ~/Applications and restarts it there.
# BIVOUAC_SCRATCH: another build folder, for builds side by side.
set -euo pipefail
cd "$(dirname "$0")"
scratch="${BIVOUAC_SCRATCH:-$PWD/.build}"
install=no
for arg in "$@"; do
  case "$arg" in
    --install) install=yes ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

# scene/pages is generated: one page per landscape.
uv run --no-project python scene/build.py
swift build -c release -j 2 --scratch-path "$scratch" --product Bivouac
binary="$(swift build -c release --scratch-path "$scratch" --show-bin-path)/Bivouac"

app=build/Bivouac.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/scene"
cp "$binary" "$app/Contents/MacOS/Bivouac"
strip -x "$app/Contents/MacOS/Bivouac"
cp Info.plist "$app/Contents/Info.plist"

# The icon is drawn by the app itself (Drawings.swift).
rm -rf build/Bivouac.iconset
"$binary" --iconset build/Bivouac.iconset
iconutil -c icns -o "$app/Contents/Resources/Bivouac.icns" build/Bivouac.iconset

for page in scene/pages/*.html; do case "$page" in *-demo.html) ;; *) cp "$page" "$app/Contents/Resources/scene/" ;; esac; done

# The requirement is fixed on the identifier: macOS then keeps the right to drive Ghostty from one build to the next.
codesign -f -s - -i paris.revah.bivouac -r='designated => identifier "paris.revah.bivouac"' "$app"
codesign --verify --strict "$app"
echo "Built $app"

if [ "$install" = yes ]; then
  target="$HOME/Applications/Bivouac.app"
  mkdir -p "$HOME/Applications"
  # Only the installed copy is stopped, never a demo running from build/.
  pkill -f "^$target/Contents/MacOS/Bivouac" || true
  # Gone for good before its files are replaced: `open` would only bring back the one that is ending.
  for _ in {1..50}; do pgrep -f "^$target/Contents/MacOS/Bivouac" >/dev/null || break; sleep 0.1; done
  rm -rf "$target"
  ditto "$app" "$target"
  open "$target"
  echo "Installed $target"
fi
