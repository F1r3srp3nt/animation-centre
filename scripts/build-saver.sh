#!/usr/bin/env bash
# Builds "HCG Animation.saver" — the macOS screen saver module — as a universal, ad-hoc signed loadable bundle.
#
#   scripts/build-saver.sh [--output dir] [--pack Samples/OrbitalCommand.hcgpack] [--version 0.2.0] [--build 2]
#
# Without --pack the bundle is a template (HCG Animation Center copies your chosen pack into it when you press
# "Install Screen Saver" and signs it again on your Mac). With --pack the pack is embedded now.
# Sources: Packages/HCGAnimationKit (C core, HCGAnimationPack, HCGPackPlayer) + Apps/HCGAnimationSaver.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/build"
PACK=""
VERSION="0.2.0"
BUILD="2"
while [ $# -gt 0 ]; do
  case "$1" in
    --output) OUT="$2"; shift 2 ;;
    --pack) PACK="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --build) BUILD="$2"; shift 2 ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
done
[ "$(uname)" = "Darwin" ] || { echo "build-saver.sh needs macOS"; exit 1; }
KIT="$ROOT/Packages/HCGAnimationKit/Sources"
SAVER="$ROOT/Apps/HCGAnimationSaver"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)$(git diff --quiet 2>/dev/null || echo +uncommitted)"
WORK="$(mktemp -d)"
FRAMEWORKS=(-framework ScreenSaver -framework AppKit -framework AVFoundation -framework CoreMedia -framework QuartzCore -framework CoreAudio)

slices=()
for arch in arm64 x86_64; do
  T="$arch-apple-macos14.0"
  B="$WORK/$arch"
  mkdir -p "$B/include"
  cp "$KIT/HCGBackgroundCore/include/HCGBackgroundCore.h" "$B/include/"
  printf 'module HCGBackgroundCore {\n  header "HCGBackgroundCore.h"\n  export *\n}\n' > "$B/include/module.modulemap"
  clang -c -O2 -target "$T" -I "$B/include" "$KIT/HCGBackgroundCore/HCGBackgroundCore.c" -o "$B/core.o"
  common=(-target "$T" -O -wmo -parse-as-library -swift-version 5 -I "$B" -I "$B/include")
  swiftc "${common[@]}" -module-name HCGAnimationPack -emit-module -emit-module-path "$B/HCGAnimationPack.swiftmodule" \
    -emit-object -o "$B/pack.o" "$KIT"/HCGAnimationPack/*.swift
  swiftc "${common[@]}" -module-name HCGPackPlayer -emit-module -emit-module-path "$B/HCGPackPlayer.swiftmodule" \
    -emit-object -o "$B/player.o" "$KIT"/HCGPackPlayer/*.swift
  swiftc "${common[@]}" -module-name HCGAnimationSaver -emit-object -o "$B/saver.o" "$SAVER"/Sources/*.swift
  # A loadable bundle (MH_BUNDLE), as Xcode builds screen savers.
  swiftc -target "$T" -Xlinker -bundle -o "$B/HCGAnimationSaver" "$B/core.o" "$B/pack.o" "$B/player.o" "$B/saver.o" "${FRAMEWORKS[@]}"
  slices+=("$B/HCGAnimationSaver")
done

BUNDLE="$OUT/HCG Animation.saver"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
lipo -create "${slices[@]}" -output "$BUNDLE/Contents/MacOS/HCGAnimationSaver"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" -e "s/__COMMIT__/$COMMIT/" "$SAVER/Info.plist" > "$BUNDLE/Contents/Info.plist"
if [ -n "$PACK" ]; then
  mkdir -p "$BUNDLE/Contents/Resources/Pack"
  cp "$PACK"/pack.json "$PACK"/preset.json "$BUNDLE/Contents/Resources/Pack/"
  python3 -I - "$PACK" "$BUNDLE/Contents/Resources/Pack" <<'PY'
import json, shutil, sys, os
src, dst = sys.argv[1], sys.argv[2]
p = json.load(open(os.path.join(src, "pack.json")))
for f in [p["media"]["file"]] + [x["file"] for x in p.get("files", [])]:
    shutil.copy2(os.path.join(src, f), os.path.join(dst, f))
PY
fi
codesign --force --sign - --timestamp=none "$BUNDLE"
codesign --verify --strict --deep "$BUNDLE"
file "$BUNDLE/Contents/MacOS/HCGAnimationSaver"
rm -rf "$WORK"
echo "== built $BUNDLE ($(lipo -archs "$BUNDLE/Contents/MacOS/HCGAnimationSaver"), commit $COMMIT$([ -n "$PACK" ] && echo ", pack embedded"))"
