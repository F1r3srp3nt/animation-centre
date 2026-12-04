# Changelog

## 0.2.0 (2)

**Silent wallpaper playback** (see `docs/AUDIO-INVESTIGATION.md`)
- The renderer plays a composition holding only the clip's video track: no audio is decoded and no audio device is
  opened. 0.1.0 only muted an enabled audio track; on a macOS VM that still ran audio output.
- Imports keep the video track only (passthrough re-mux), as the iOS importer does.
- AirPlay off for background players; never keeps the display awake. No Now Playing, remote commands, audio engine,
  capture or microphone (checked in CI on the app, the probe and the screen saver).
- Old players are released on wallpaper change, stop and quit; the video layer is replaced on release so a visible
  layer cannot keep a released player alive. Tests count live players.
- `hcg-audio-probe` (read-only Core Audio per-process activity) and `airpods-switch-test.sh` for the AirPods test.

**Screen saver / Lock Screen** (see `docs/LOCK-SCREEN.md`, `docs/INSTALL-MAC.md`)
- `HCG Animation.saver`: plays the pack's new **Screen Saver** placement (trim, loop, speed, scaling, still) with the
  same silent renderer; still in System Settings thumbnails; releases its player on stop / `willstop`.
- The app installs it with your clip (signed on your Mac), opens the right System Settings panes, starts and removes
  it, and shows the status of every surface (desktop, screen saver, locked session, wake, login / FileVault).
- Opt-in still fallback: the clip's still as system wallpaper (Lock Screen, wake, login window), previous wallpaper
  restored per display.

**Sidebar**
- HCG wordmark; obsidian / navy surfaces, chrome edges, cyan selection, restrained violet light.
- Navigation (Library, Desktop, Screen Saver / Lock Screen, Catalog, Compatibility) separate from the library.
- Library: search (⌘F), sort, larger thumbnails, editable names (double-click / Return), readable metadata, full file
  details in tooltips, placement badges, illuminated selection, ↑/↓ navigation, VoiceOver labels and actions.
- Prominent Import; bottom playback dock (thumbnail, title, status, pause, stop); resizable (250–460 pt).
- Desktop and Screen Saver / Lock Screen pages.

**Format**: `screen-saver` placement (minor addition to pack v1; older readers ignore it). Kit 0.2.0.

## 0.1.0 (1)

First milestone: Mac studio and desktop player, portable animation pack, Maker-built demo, one-item catalog.
