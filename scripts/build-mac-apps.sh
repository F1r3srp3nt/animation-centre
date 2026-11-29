#!/usr/bin/env bash
# Builds the macOS apps of the animation pipeline (macOS 14+, ad-hoc signed, not notarised):
#
#   scripts/build-mac-apps.sh studio      [--universal] [--output DIR]   → "Animation Studio ⭐.app"
#   scripts/build-mac-apps.sh embed-demo  [--universal] [--output DIR]   → "HCG Embed Demo.app"
#   scripts/build-mac-apps.sh center      [--universal] [--output DIR]   → "Animation Center - macOS.app" (build-app.sh)
#   scripts/build-mac-apps.sh all         [--universal] [--output DIR]
#
# Nothing is published, notarised, uploaded or installed: releases stay manual.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
WHAT="${1:-all}"; shift || true
OUT="$ROOT/build"; VERSION="0.2.0"; BUILD="1"; ARCHS=(); PASS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --universal) ARCHS=(--arch arm64 --arch x86_64); PASS+=(--universal); shift ;;
    --output) OUT="$2"; PASS+=(--output "$2"); shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --build) BUILD="$2"; shift 2 ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
done
[ "$(uname)" = "Darwin" ] || { echo "build-mac-apps.sh needs macOS (Xcode or the Command Line Tools)"; exit 1; }
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)$(git diff --quiet 2>/dev/null || echo +uncommitted)"
mkdir -p "$OUT"

# build_app <package dir> <product> <app name> <info.plist> <icon png or ""> [resource dirs…]
build_app() {
  local pkg="$1" product="$2" name="$3" plist="$4" icon="$5"; shift 5
  echo "== swift build $product (release ${ARCHS[*]:-native})"
  swift build -c release --package-path "$pkg" --product "$product" ${ARCHS[@]+"${ARCHS[@]}"}
  local bin; bin="$(swift build -c release --package-path "$pkg" --product "$product" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"
  local app="$OUT/$name.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$bin/$product" "$app/Contents/MacOS/$product"
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" -e "s/__COMMIT__/$COMMIT/" "$plist" > "$app/Contents/Info.plist"
  printf 'APPL????' > "$app/Contents/PkgInfo"
  for r in "$@"; do cp -R "$r" "$app/Contents/Resources/"; done
  if [ -n "$icon" ]; then
    local iconset; iconset="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$iconset"
    for s in 16 32 128 256 512; do
      sips -z $s $s "$icon" --out "$iconset/icon_${s}x${s}.png" >/dev/null
      sips -z $((s*2)) $((s*2)) "$icon" --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
  fi
  codesign --force --sign - --timestamp=none "$app"
  codesign --verify --strict --deep "$app"
  plutil -lint "$app/Contents/Info.plist" >/dev/null
  echo "== built $app ($(lipo -archs "$app/Contents/MacOS/$product"), commit $COMMIT)"
}

case "$WHAT" in studio|embed-demo|center|all) ;; *) echo "unknown target $WHAT (studio, embed-demo, center, all)"; exit 2 ;; esac
if [ "$WHAT" = studio ] || [ "$WHAT" = all ]; then
  build_app Apps/AnimationStudio AnimationStudio "Animation Studio ⭐" Apps/AnimationStudio/Resources/Info.plist \
    Apps/AnimationStudio/Resources/AppIcon-1024.png
fi
if [ "$WHAT" = embed-demo ] || [ "$WHAT" = all ]; then
  build_app Samples/EmbedDemo HCGEmbedDemo "HCG Embed Demo" Samples/EmbedDemo/Resources/Info.plist "" \
    Samples/HCGOrbit.hcganim
fi
if [ "$WHAT" = center ] || [ "$WHAT" = all ]; then
  scripts/build-app.sh ${PASS[@]+"${PASS[@]}"} --version "$VERSION" --build "$BUILD"
fi
