#!/usr/bin/env bash
# Does HCG Animation Center make AirPods (Max) switch from the iPhone to the Mac?
#
# Run on your Mac while music plays from the iPhone through the AirPods Max. Three phases of the same length:
#   A  HCG Animation Center fully quit (no process at all)
#   B  app running, no wallpaper
#   C  app running a silent desktop wallpaper
# For each phase it records, second by second, which processes run audio output/input (hcg-audio-probe, read-only),
# the Mac's processes named HCG / screen saver, and asks you how many times the AirPods switched to the Mac.
#
#   scripts/airpods-switch-test.sh --app "/Applications/HCG Animation Center.app" [--minutes 5] [--probe path/to/hcg-audio-probe]
#                                  [--use-my-wallpaper]   (phase C resumes your last applied wallpaper instead of the sample)
#
# Results: ~/Desktop/hcg-airpods-test-<time>/results.md (+ one probe log per phase).
set -euo pipefail
APP="/Applications/HCG Animation Center.app"
MINUTES=5
PROBE=""
WALLPAPER_ARGS=(--apply-sample)
while [ $# -gt 0 ]; do
  case "$1" in
    --app) APP="$2"; shift 2 ;;
    --minutes) MINUTES="$2"; shift 2 ;;
    --probe) PROBE="$2"; shift 2 ;;
    --use-my-wallpaper) WALLPAPER_ARGS=(); shift ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
done
[ -d "$APP" ] || { echo "No app at $APP (use --app)"; exit 1; }
if [ -z "$PROBE" ]; then PROBE="$(dirname "$APP")/hcg-audio-probe"; fi
[ -x "$PROBE" ] || { echo "hcg-audio-probe not found (use --probe; it ships next to the app in the download)"; exit 1; }
EXE="$APP/Contents/MacOS/HCGAnimationCenter"
OUT="$HOME/Desktop/hcg-airpods-test-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
SECONDS_PER_PHASE=$((MINUTES * 60))

quit_app() {
  osascript -e 'tell application id "com.hakmicapitalgroup.animationcenter.mac" to quit' >/dev/null 2>&1 || true
  sleep 3
  pkill -f "$EXE" 2>/dev/null || true
  sleep 1
}

processes() { pgrep -fl "HCGAnimationCenter|HCGAnimationSaver|legacyScreenSaver|ScreenSaverEngine|HCGPackDemo" || echo "(none)"; }

{
  echo "# AirPods switching test — $(date)"
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| macOS | $(sw_vers -productVersion) ($(sw_vers -buildVersion)) |"
  echo "| Mac | $(sysctl -n hw.model) · $(sysctl -n machdep.cpu.brand_string) |"
  echo "| App | $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print :HCGGitCommit' "$APP/Contents/Info.plist" 2>/dev/null || echo ?)) |"
  echo "| Phase length | $MINUTES min |"
  echo "| AirPods | $(system_profiler SPBluetoothDataType 2>/dev/null | grep -i -m1 'AirPods' | sed 's/^ *//' || echo 'not listed') |"
  echo
} > "$OUT/results.md"

run_phase() {
  local id="$1" title="$2"
  echo
  echo "=== Phase $id — $title ($MINUTES min). Keep iPhone music playing through the AirPods Max; don't use audio on the Mac."
  echo "Processes before: $(processes | tr '\n' ' ')"
  "$PROBE" --seconds "$SECONDS_PER_PHASE" --interval 1 --log "$OUT/probe-$id.log" >/dev/null &
  local probe_pid=$!
  local start; start="$(date '+%Y-%m-%d %H:%M:%S')"
  wait "$probe_pid"
  log show --start "$start" --predicate 'process == "audioaccessoryd" OR process == "bluetoothd"' --style compact > "$OUT/system-log-$id.txt" 2>/dev/null || true
  local hcg_output="no"
  grep -E "HCGAnimation|animationcenter" "$OUT/probe-$id.log" | grep -q "OUTPUT\|INPUT" && hcg_output="YES"
  read -r -p "Phase $id: how many times did the AirPods switch to the Mac? " switches
  {
    echo "## Phase $id — $title"
    echo
    echo "- AirPods switches to the Mac (you counted): **${switches:-?}**"
    echo "- HCG Animation Center ran audio output/input during the phase (probe): **$hcg_output**"
    echo "- Processes that ran audio I/O (probe, changes only):"
    echo '```'
    grep "audio I/O\|default output" "$OUT/probe-$id.log" || true
    echo '```'
    echo "- HCG / screen-saver processes at the end of the phase:"
    echo '```'
    processes
    echo '```'
    echo "- Raw audioaccessoryd/bluetoothd log: \`system-log-$id.txt\` ($(wc -l < "$OUT/system-log-$id.txt" | tr -d ' ') lines)"
    echo
  } >> "$OUT/results.md"
}

quit_app
echo "Phase A: HCG Animation Center must be fully quit. Running now: $(processes | tr '\n' ' ')"
run_phase A "app fully quit"

open -n "$APP" --args --no-resume --no-editor
sleep 5
run_phase B "app running, no wallpaper"

quit_app
open -n "$APP" --args --no-editor ${WALLPAPER_ARGS[@]+"${WALLPAPER_ARGS[@]}"}
sleep 8
run_phase C "silent wallpaper playing"

quit_app
{
  echo "## After quitting"
  echo
  echo '```'
  processes
  echo '```'
  echo
  echo "Observed = your counts and the probe logs above. Anything else is an assumption."
} >> "$OUT/results.md"
echo
echo "Done: $OUT/results.md"
