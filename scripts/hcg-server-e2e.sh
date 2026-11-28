#!/usr/bin/env bash
# End-to-end check of the HCG Server transfer path against a REAL HCG Server agent (not a mock).
#
#   scripts/hcg-server-e2e.sh --server-src /path/to/HCG-Server --hcganim /path/to/hcganim [--out DIR]
#
# Builds hcg-agent from the given HCG-Server checkout (Go 1.25+), runs it on private loopback ports with a throwaway
# data folder and the development file credential store, approves one folder with the logical name
# "animation/library", then with hcganim:
#   1. creates the sample project, imports a real H.264 clip (> 4 MB, so uploads take several chunks), exports
#   2. uploads the package (every file committed with a server-verified SHA-256), browses it, downloads it into an
#      empty library, validates it, and compares it byte for byte with the original
#   3. refusals: re-upload without --overwrite, a wrong token, a non-loopback URL, a file tampered with on the
#      server's disk (download refused, library unchanged), an incomplete upload (listed as unavailable)
# Nothing outside the temporary folders is touched; the agent is stopped at the end.
set -euo pipefail
SERVER_SRC=""; HCGANIM=""; OUT="$(mktemp -d)"
while [ $# -gt 0 ]; do
  case "$1" in
    --server-src) SERVER_SRC="$2"; shift 2 ;;
    --hcganim) HCGANIM="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
done
[ -d "$SERVER_SRC/cmd/hcg-agent" ] || { echo "--server-src must be an HCG-Server checkout"; exit 2; }
[ -x "$HCGANIM" ] || { echo "--hcganim must be the hcganim binary"; exit 2; }
command -v ffmpeg >/dev/null || { echo "ffmpeg is needed to make the test clip"; exit 2; }
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
W="$OUT/work"; rm -rf "$W"; mkdir -p "$W"
LOG="$OUT/hcg-server-e2e.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
pass() { say "PASS $*"; }
die() { say "FAIL $*"; exit 1; }

say "== HCG Server: $(git -C "$SERVER_SRC" log -1 --format='%h %s' 2>/dev/null || echo unknown)"
(cd "$SERVER_SRC" && go build -o "$W/hcg-agent" ./cmd/hcg-agent)
PORT=$((17000 + RANDOM % 2000)); PEER=$((PORT + 1))
AG=("$W/hcg-agent"); DATA=(--data-dir "$W/data" --credential-store file)
"${AG[@]}" run "${DATA[@]}" --admin-listen 127.0.0.1:$PORT --peer-listen 127.0.0.1:$PEER --name animation-e2e > "$W/agent.log" 2>&1 &
AGENT_PID=$!
trap 'kill $AGENT_PID 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do curl -sf "http://127.0.0.1:$PORT/healthz" >/dev/null && break; sleep 0.2; done
URL="http://127.0.0.1:$PORT"
S=(--url "$URL" --token-file "$W/token")
"$HCGANIM" server health --url "$URL" | tee -a "$LOG"

mkdir -p "$W/server-library"
"${AG[@]}" roots add "$W/server-library" --name "Animation Library" "${DATA[@]}" | tee -a "$LOG"
"${AG[@]}" admin-url "${DATA[@]}" | sed 's/.*#token=//' | python3 -c 'import sys,urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()), end="")' > "$W/token"
chmod 600 "$W/token"
ROOT=$("$HCGANIM" server roots "${S[@]}" | awk -F'\t' '$2=="Animation Library"{print $1}')
[ -n "$ROOT" ] || die "approved root not listed"
curl -sf -X PATCH -H "Authorization: Bearer $(cat "$W/token")" -d '{"logicalName":"animation/library"}' \
  "$URL/api/v1/storage/roots/$ROOT" >/dev/null
[ "$("$HCGANIM" server resolve animation/library "${S[@]}" | cut -f1)" = "$ROOT" ] && pass "logical name animation/library resolves to $ROOT"

say "== 1. project → package"
ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1280x720:rate=30" -t 8 -c:v libx264 -pix_fmt yuv420p \
  -b:v 8M -maxrate 8M -bufsize 8M -movflags +faststart "$W/clip.mp4"
CLIP_BYTES=$(stat -c %s "$W/clip.mp4" 2>/dev/null || stat -f %z "$W/clip.mp4")
[ "$CLIP_BYTES" -gt $((4 << 20)) ] || die "test clip is only $CLIP_BYTES bytes (needs > 4 MB for multi-chunk uploads)"
"$HCGANIM" sample-project "$W/Orbit.hcgstudio" | tee -a "$LOG"
"$HCGANIM" import "$W/Orbit.hcgstudio" "$W/clip.mp4" --kind video --width 1280 --height 720 --duration 8 --codec avc1 --plane | tee -a "$LOG"
"$HCGANIM" export "$W/Orbit.hcgstudio" "$W/export/HCG Orbit.hcganim" | tee -a "$LOG"
"$HCGANIM" validate "$W/export/HCG Orbit.hcganim" | tee -a "$LOG"

say "== 2. upload, browse, download, compare"
REMOTE=$("$HCGANIM" server upload "$W/export/HCG Orbit.hcganim" "$ROOT" packages "${S[@]}" | tee -a "$LOG" | sed 's/^uploaded → //; s/ (.*//')
[ "$REMOTE" = "packages/HCG-Orbit-1.0.0.hcganim" ] || die "unexpected remote path $REMOTE"
pass "uploaded $(du -sh "$W/export/HCG Orbit.hcganim" | cut -f1) in $(( (CLIP_BYTES >> 22) + 1 ))+ chunks"
grep -q "client hash verified: true" <(curl -sf -H "Authorization: Bearer $(cat "$W/token")" "$URL/api/v1/activity?limit=50") \
  && pass "HCG Server's activity log records client-verified SHA-256 commits"
"$HCGANIM" server browse "$ROOT" packages "${S[@]}" | tee -a "$LOG" | grep -q "HCG Orbit	1.0.0" && pass "browse lists the package with its manifest"
"$HCGANIM" server download "$ROOT" "$REMOTE" "$W/library" "${S[@]}" | tee -a "$LOG"
diff -r "$W/export/HCG Orbit.hcganim" "$W/library/HCG-Orbit-1.0.0.hcganim" && pass "downloaded package is byte-identical to the export"
"$HCGANIM" validate "$W/library/HCG-Orbit-1.0.0.hcganim" | tee -a "$LOG"
[ -z "$(find "$W/library" -name '.download-*')" ] && pass "no staging folders left in the library"

say "== 3. refusals"
if "$HCGANIM" server upload "$W/export/HCG Orbit.hcganim" "$ROOT" packages "${S[@]}" 2>"$W/err"; then die "re-upload without --overwrite was accepted"; fi
grep -q "already on the server" "$W/err" && pass "re-upload refused: $(cat "$W/err")"
printf 'not-the-token' > "$W/bad-token"
if "$HCGANIM" server roots --url "$URL" --token-file "$W/bad-token" 2>"$W/err"; then die "wrong token accepted"; fi
grep -q "refused the admin token" "$W/err" && pass "wrong token refused: $(cat "$W/err")"
if "$HCGANIM" server roots --url "http://192.0.2.10:$PORT" --token-file "$W/token" 2>"$W/err"; then die "non-loopback URL accepted"; fi
grep -q "Only the local HCG Server" "$W/err" && pass "non-loopback URL refused before any request"
# Tamper with the clip on the server's disk (as a damaged drive or another writer would).
CLIP_REMOTE=$(find "$W/server-library/$REMOTE/media" -name '*.mp4' | head -1)
printf 'X' | dd of="$CLIP_REMOTE" bs=1 seek=5000 conv=notrunc status=none
if "$HCGANIM" server download "$ROOT" "$REMOTE" "$W/library2" "${S[@]}" 2>"$W/err"; then die "tampered package was installed"; fi
pass "tampered file refused: $(cat "$W/err")"
[ -z "$(ls -A "$W/library2" 2>/dev/null)" ] && pass "library unchanged after the refused download"
# Incomplete upload: a package folder without a manifest.
mkdir -p "$W/server-library/packages/Half-1.0.0.hcganim"
"$HCGANIM" server browse "$ROOT" packages "${S[@]}" | tee -a "$LOG" | grep -q "Half-1.0.0.hcganim	(unavailable: Incomplete upload" \
  && pass "incomplete upload listed as unavailable, never downloaded"

say "== all HCG Server transfer checks passed"
