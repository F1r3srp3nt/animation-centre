# Install HCG Animation Center on your Mac

The download (`HCG-Animation-Center-mac.zip`) contains:

| Item | What it is |
|---|---|
| `HCG Animation Center.app` | The studio, desktop player and menu bar control (universal, macOS 14+) |
| `HCG Animation.saver` | The screen saver module with the sample *HCG Orbital Command* inside (optional — the app can install it with **your** clip) |
| `hcg-audio-probe` | Read-only tool that shows which processes run audio output/input (for the AirPods test) |
| `airpods-switch-test.sh` | The guided AirPods Max test (`docs/AUDIO-INVESTIGATION.md`) |
| `INSTALL-MAC.md` | This page |

Everything is ad-hoc signed and **not notarised** (release stays manual), so macOS asks once:

1. Move `HCG Animation Center.app` to **Applications**.
2. Right-click it → **Open** → **Open**. (Or: `xattr -dr com.apple.quarantine "/Applications/HCG Animation Center.app"`.)

## Desktop

Library → select a clip → **Apply to Desktop** (⌘↩). Pause / Stop from the sidebar dock or the menu bar. Stopping or
quitting shows your normal wallpaper again (it is never changed by the desktop player).

## Screen saver — show the animation while the Mac is locked

**Install (recommended: from the app, with your clip):** Library → select the clip → edit its **Screen Saver**
placement (trim, loop, speed, scaling, still) → sidebar **Screen Saver / Lock Screen** → **Install with “…”**.
The app copies the pack into the module, signs it on your Mac and puts it in `~/Library/Screen Savers/`.

*By hand (sample clip only):* double-click `HCG Animation.saver` → **Install for this user only**.

**Select:** System Settings › **Screen Saver** → choose **HCG Animation** (the thumbnail shows the still frame).

**Make it the lock picture:** System Settings › **Lock Screen** →
*Require password after screen saver begins or display is turned off* → **Immediately**, and set
*Start Screen Saver when inactive*. Optional: Desktop & Dock › **Hot Corners…** › *Start Screen Saver* to lock with
the animation instantly. Your password / Touch ID / Apple Watch unlock work exactly as before.

**Update:** press *Update with “…”* in the app after editing; the running screen-saver host picks it up the next time
the screen saver starts (if not, log out and in once).

**Remove:** the app's **Remove…** (moves it to the Trash), or delete `~/Library/Screen Savers/HCG Animation.saver`,
then pick another screen saver in System Settings › Screen Saver.

## Still frame on the Lock Screen and login window (optional)

Screen Saver / Lock Screen page → **Use “…” Still as Wallpaper**: your system wallpaper becomes the clip's still on
every display (that is what the Lock Screen, wake-while-locked and the login window show). **Restore My Wallpaper**
puts back the wallpaper each display had before.

## Self-test

```bash
"/Applications/HCG Animation Center.app/Contents/MacOS/HCGAnimationCenter" --self-test --report ~/Desktop/hcg-self-test.json --screenshots ~/Desktop/hcg-screens
```

It uses its own temporary library and settings. Add `--include-wallpaper-test` only if you accept that it briefly
changes and then restores your wallpaper.

## Uninstall

Quit from the menu bar, delete the app, `~/Library/Screen Savers/HCG Animation.saver` and (optional)
`~/Library/Application Support/HCG Animation Center`. If the still fallback was on, press *Restore My Wallpaper* first.
