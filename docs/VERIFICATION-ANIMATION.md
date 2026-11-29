# Verification — Animation Studio ⭐, Animation Center - macOS, HCGAnimationPlayer

What was run, where, and what it showed. Machines: GitHub-hosted **macOS 26.7.2 virtual machines** (Apple M1
Virtual, Apple Paravirtual GPU, one 1024×768 display) and a **Linux x86_64** container. Nothing has been run on a
physical Mac yet; the hardware pass is in [MAC-HARDWARE-CHECKLIST.md](MAC-HARDWARE-CHECKLIST.md) plus the items at
the end of this page.

Reference runs: CI **46206279791** (commit `e1d06cc`, numbers below) and **46207471963** (commit `7b398cb`, final
layout; same checks, all five jobs green). Evidence (reports and screenshots from the final run):
[evidence/animation/](evidence/animation/).

## Portable core (Linux, CI job `format-linux`, and locally with Swift 6.1.3)

`swift test` in `Packages/HCGAnimationKit`: **60 tests** (35 new + 25 existing pack v1 tests), 0 failures.
New coverage: value encoding; event names and safe paths; timeline evaluation and easing; parameter bindings;
controller play/pause/stop/seek/loop/rate, triggers, engine events, clamping, refusals, Reduce Motion / Low Power
policies; project editing, save → reopen (exact), stable ids and versioned re-export, deterministic export,
tampered project assets; package refusals (changed media, changed scene, undeclared file, symlink, `../` path,
newer format/engine version, foreign format, missing/circular dependencies, undeclared trigger parameter, size and
count limits, a failed export leaving nothing behind); the HCG Server client's loopback-only rule and query encoding.
`hcganim` re-exports the sample project and `diff -r` shows `Samples/HCGOrbit.hcganim` is reproducible.

## The vertical slice (CI job `pipeline`, one GUI session, each stage feeding the next)

**1–3. Animation Studio ⭐** (`--self-test`, through the same model calls as the UI, real window and viewport): 12/12

| Check | Result |
|---|---|
| Main window and 3D viewport on screen | ✅ |
| Objects created (box, sphere parented to it, plane) and animated with keyframes | ✅ 2 tracks × 3 keyframes (auto-key from the inspector path) |
| Engine evaluates the timeline | ✅ rotation at 1 s = [0, 90, 15] |
| Viewport redraws as the playhead moves | ✅ 3.20 % of pixels changed between 0 s and 1 s |
| Preview playback advances and pauses | ✅ 1.19 s after 1.2 s; unchanged while paused |
| 4K H.264 video imported and placed on a plane | ✅ 3840×2160, 12 s, `avc1` |
| Video frames drawn on the video plane | ✅ colour spread 31.6 at the plane's centre (found a real bug first: a white/black plane — fixed) |
| Project saved and reopened identically; reopened in the editor | ✅ |
| Target compatibility before export | ✅ `macos.center`/`macos.embedded` supported, `ios.embedded` limited |
| Package exported (with rendered poster) and validated with all SHA-256 | ✅ 3 assets |
| Re-export keeps the package id, raises the version | ✅ 1.0.0 → 1.0.1 |

**4. Animation Center - macOS** opens the package Studio exported (`--self-test-packages`): 19/19

| Check | Result |
|---|---|
| Import after full validation | ✅ |
| Preview plays; picture moves; Pause stops rendering; `app.play` trigger restarts | ✅ 102 frames / 1.5 s; 6.48 % changed; +0 frames paused |
| Desktop: one window per display at the desktop level, mouse-transparent, all Spaces, rendering | ✅ level −2147483623 |
| 3D desktop capped at 30 fps | ✅ 25 frames in 1.5 s |
| Locked screen pauses rendering | ✅ (found a real bug first: SceneKit kept rendering while "paused" — fixed) |
| Reduce Motion shows the still frame, no rendering; resumes afterwards | ✅ |
| Chosen display only | ✅ |
| Stop closes every desktop window | ✅ 0 left |
| Video file → validated video package → desktop wallpaper playing | ✅ video time 1.86 → 3.40 s |
| Scaling change while playing; Pause holds the video | ✅ |
| Video packs and animation packages never share the desktop | ✅ |
| Capability report: Lock Screen = no public API, displays counted | ✅ |

Seen **from outside the app** with `screencapture` ([before](evidence/animation/desktop-1-before.jpg), [playing](evidence/animation/desktop-2-package-playing.jpg), [after quit](evidence/animation/desktop-3-after-quit.jpg)): the desktop differs from the normal
desktop by 20.8 % while the exported 3D package plays behind the icons, changes by 10.8 % between frames 1 s apart,
and is **identical (0.0000)** to the original after quit.

**5. HCG Embed Demo** embeds the package and starts it from a real `NSButton` (`performClick`): 13/13, for both the
Studio export and the bundled `HCGOrbit.hcganim` — waits for the host (no rendering before the click), button starts
playback (78 frames / 1.2 s, picture moves 4.84 %), Pause stops time and rendering, Resume continues, undeclared
parameters and wrong types refused, hosts cannot fake `timeline.*` events, Reduce Motion → still frame without
rendering, Stop rewinds.

**Unchanged first milestone:** the legacy video-pack self-test (desktop apply/stop ×20, displays, sleep/wake,
policies, restore) and the HCG Executable Maker demo still pass in the same runs.

## Player SDK on iOS (CI job `player-sdk-apple`)

`HCGAnimationPlayer` (SceneKit adapter, SwiftUI wrapper, conditions observer) **compiles for the iOS Simulator**
(`xcodebuild … generic/platform=iOS Simulator`). It has not been run on a simulator or a device.

## HCG Server transfer (Linux, real agent)

[evidence/hcg-server-e2e-linux.txt](evidence/hcg-server-e2e-linux.txt): `hcg-agent` built from HCG-Server `d36efba`
with Go 1.25.4, `hcganim` 0.2 (static Linux build). Logical-name resolve, 8 MB package uploaded in multi-chunk
verified sessions, browsed, downloaded byte-identical; re-upload, wrong token, non-loopback URL, server-side
tampering and an incomplete upload all refused. Not run in macOS CI (HCG-Server is a private repository the CI token
cannot fetch); the Studio panel uses the same client code.

## Not verified yet (needs a physical Mac or a person)

- Studio's interactive editing by hand: clicking in the viewport, dragging the playhead, editing inspector fields,
  the export and HCG Server sheets (the self-test drives the same model calls, not the controls).
- Several physical displays, display hot-plug, real sleep/wake and screen lock (the lock path was exercised by
  posting the same suspension the system notification triggers), Low Power Mode, Retina/ProMotion, macOS 27.
- The HCG Server panel against a running agent on a Mac; pairing a second device and transferring through it.
- The iOS adapter on a simulator or device.
