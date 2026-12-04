#!/usr/bin/env bash
# Read-only report of everything that decides what shows when this Mac locks. Changes nothing.
#   scripts/lock-screen-status.sh > ~/Desktop/hcg-lock-status.txt
echo "== Mac";            sw_vers; sysctl -n hw.model
echo "== FileVault";      fdesetup status 2>/dev/null || echo "(fdesetup unavailable)"
echo "== Screen lock";    sysadminctl -screenLock status 2>&1 | tail -1
echo "== Screen saver idle time (s)"; defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null || echo "(not set: System Settings default)"
echo "== Selected module (legacy key; macOS 14+ may keep the choice elsewhere)"
defaults -currentHost read com.apple.screensaver moduleDict 2>/dev/null || echo "(not set)"
if grep -q "HCG Animation.saver" "$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist" 2>/dev/null; then
  echo "System Settings store mentions HCG Animation.saver: yes"; else echo "System Settings store mentions HCG Animation.saver: no / unknown"; fi
echo "== Hot corners (5 = Start Screen Saver, 13 = Lock Screen)"
for c in tl tr bl br; do printf '%s=%s ' "$c" "$(defaults read com.apple.dock wvous-$c-corner 2>/dev/null || echo -)"; done; echo
echo "== Installed module"
S="$HOME/Library/Screen Savers/HCG Animation.saver"
if [ -d "$S" ]; then
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :HCGGitCommit' "$S/Contents/Info.plist"
  python3 -c "import json,sys;p=json.load(open(sys.argv[1]));print('pack:',p['name'],p['id'],'placements:',','.join(sorted(p['placements'])))" "$S/Contents/Resources/Pack/pack.json" 2>/dev/null
  codesign --verify --strict --deep "$S" && echo "signature: valid"
else echo "(not installed)"; fi
echo "== Processes"; pgrep -fl "HCGAnimationCenter|ScreenSaverEngine|legacyScreenSaver|HCGAnimationSaver" || echo "(none)"
echo "== Screen saver module log (last 30 lines)"
find "$HOME/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver" "$TMPDIR" -name hcg-animation-saver.log 2>/dev/null | head -1 | xargs -I{} tail -30 "{}" 2>/dev/null || echo "(no log yet)"
