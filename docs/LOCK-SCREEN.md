# Showing the animation while the Mac is locked

## What macOS allows (and what this app does), per surface

| # | Surface | Animated? | How | Limitations |
|---|---|---|---|---|
| 1 | **Desktop** | ✅ yes | Desktop player: borderless windows at the desktop level, one per display | Unlocked session only. Not shown on the Lock Screen. |
| 2 | **Screen saver** | ✅ yes | **`HCG Animation.saver`** (ScreenSaver.framework), the pack's *Screen Saver* placement: trim, loop / play once, speed, fill / fit / crop, still frame. Silent (video-only). Runs in macOS's `legacyScreenSaver` host, so the app can be quit. | You select it in System Settings (no public API to select). The System Settings thumbnail shows the still. |
| 3 | **Locking a signed-in session** | ✅ while the screen saver runs | With *Require password after screen saver begins… = Immediately*, starting the screen saver (hot corner, idle, the app's *Start Now*) locks the Mac and shows the animation. Any key/click → macOS's own password / Touch ID prompt. | **⌃⌘Q / Lock Screen** shows the Lock Screen first (system wallpaper — still); the screen saver starts over it after the idle time. The animation is never drawn above authentication. |
| 4 | **Wake from sleep while locked** | ⛔ still only | Lock Screen with the system wallpaper; optional **still fallback** makes that wallpaper the clip's still. The screen saver starts again after the idle time. | macOS draws this screen; no app can animate it. |
| 5 | **Login after logout / restart, FileVault pre-boot** | ⛔ still only (macOS-controlled) | The login window shows a still derived from the system wallpaper; the still fallback changes that wallpaper. | Drawn before your session exists; FileVault pre-boot uses its own cached image — whether it follows a changed wallpaper is decided by macOS and **not yet verified on your Mac**. |

Not done, by design: no overlay window above the Lock Screen or authentication, no change to locking, no SIP changes, no
writes to protected system files, no private APIs. The still fallback uses the public `NSWorkspace.setDesktopImageURL`
and is **opt-in**, with the previous wallpaper of each display recorded and restored.

## Using it

See `INSTALL-MAC.md` (install, select, lock settings, update, remove). In the app: sidebar **Screen Saver / Lock
Screen** shows this Mac's macOS version, the status of all five surfaces, and buttons for each setup step.

## How the module works

- Bundle: `HCG Animation.saver`, executable `HCGAnimationSaver` (universal MH_BUNDLE), principal class
  `HCGAnimationSaverView`, built by `scripts/build-saver.sh` from the same kit sources as the app.
- Content: `Contents/Resources/Pack/` — a complete animation pack (pack.json, preset.json, media, stills). The app
  writes your chosen pack there and signs the bundle ad hoc on your Mac. The module never reads the app's library, so
  it works inside macOS's sandboxed screen-saver host.
- Placement: *Screen Saver* (falls back to *Desktop* for older packs). Reduce Motion / Low Power follow the placement
  (Low Power "normal background" shows the still, since a screen saver has nothing behind it). Heat → still.
- Silence: same video-only composition as the desktop; no audio device is opened.
- Resources: player released in `stopAnimation` and on `com.apple.screensaver.willstop` (the macOS 14+ host can keep
  module instances alive after the saver stops).
- Diagnostics: `hcg-animation-saver.log` in the host's temporary folder
  (`~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data/tmp/` on macOS 14+).

## Verified on macOS virtual machines (simulated environment)

See `VERIFICATION.md`: the module loads the way macOS loads it (bundle → principal class → `ScreenSaverView`), plays
with 0 audio tracks and no audio I/O, and releases its player on stop; the app installs it with a pack and a valid
signature; the still fallback sets and restores the wallpaper; and (informational) the module was started in macOS's
own `ScreenSaverEngine` — which showed Apple's default saver: on macOS 26 the legacy selection key is ignored, so
selection has to be done in System Settings (as the app instructs). **Locking, Touch ID, sleep/wake while locked, multiple real displays and login/FileVault were
not tested** — a VM in CI cannot lock securely or reboot through FileVault.

## Test on your Mac (observed results go here)

Before testing, run `lock-screen-status.sh` (in the download) and keep its output.

Prepare: install and select the screen saver with your clip; Lock Screen → require password **Immediately**; a hot
corner for *Start Screen Saver*; an external display connected for L6.

| # | Test | Expected | Observed |
|---|---|---|---|
| L1 | Desktop: Apply, then Stop | animation behind icons; normal wallpaper after Stop | not yet run |
| L2 | Hot corner → screen saver | animation on every display, silent; AirPods stay on the iPhone | not yet run |
| L3 | Move the mouse / press a key | macOS password prompt; **Touch ID works**; desktop as before after unlock | not yet run |
| L4 | ⌃⌘Q, wait past the idle time | Lock Screen (still), then the screen saver animation over it | not yet run |
| L5 | Lock, sleep (Apple menu › Sleep / close the lid), wake | Lock Screen with the wallpaper (still fallback if on); unlock with password / Touch ID | not yet run |
| L6 | Two displays during L2 and L5 | animation on both; nothing stuck after unlock | not yet run |
| L7 | Log out / restart with FileVault on | login and FileVault screens show a still (record which image) | not yet run |
| L8 | Remove (app › Remove…) | module gone from System Settings; another saver selected | not yet run |
| L9 | After L2–L8: `pgrep -fl legacyScreenSaver` and `hcg-audio-probe --seconds 30` | no audio I/O from `legacyScreenSaver`; note whether it lingers | not yet run |
| L10 | Still fallback on, then Restore My Wallpaper | Lock Screen shows the still; previous wallpaper back on every display | not yet run |

Record the results in this table (or send them back) — they are the observed evidence; everything above them is
design or VM evidence.
