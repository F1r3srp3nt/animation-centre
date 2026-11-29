# HCG animation package — format version 1 (`.hcganim`)

Identifier `com.hakmicapitalgroup.animation-package`, `formatVersion` **1**, engine feature level **1**.
Reference implementation: `Packages/HCGAnimationKit/Sources/HCGAnimationFormat` (Foundation only; Linux-tested).
Sample: [`Samples/HCGOrbit.hcganim`](../Samples/HCGOrbit.hcganim) (reproducible: CI re-exports it and diffs).
Pack v1 (`.hcgpack`, video placements — [PACK-FORMAT.md](PACK-FORMAT.md)) remains a separate, supported format.

## A package is a folder

```
HCG Orbit.hcganim/
  manifest.json              the manifest (below)
  scenes/scene-main.json     a scene document (com.hakmicapitalgroup.animation-scene v1)
  media/video-….mp4          videos (H.264/HEVC in MP4/MOV/M4V)
  images/image-….png         images (PNG/JPEG)
  poster.png                 optional poster
```

## manifest.json

```json
{
  "format": "com.hakmicapitalgroup.animation-package",
  "formatVersion": 1,
  "id": "8D4F5C2A-6B1E-4A97-9D33-1F0E2C7B5A10",
  "version": "1.0.0",
  "name": "HCG Orbit",
  "created": "2026-11-28T00:00:00Z",
  "generator": { "app": "Animation Studio ⭐", "version": "0.2.0" },
  "entry": "scene-main",
  "poster": "image-poster",
  "assets": [
    { "id": "scene-main", "kind": "scene", "file": "scenes/scene-main.json", "bytes": 6123, "sha256": "…",
      "dependencies": ["video-2448eed658"] },
    { "id": "video-2448eed658", "kind": "video", "file": "media/video-2448eed658.mp4", "bytes": 8051865, "sha256": "…",
      "dependencies": [], "media": { "width": 1280, "height": 720, "duration": 8, "codec": "avc1" } }
  ],
  "playback": { "duration": 4, "loop": true, "autoplay": true, "rate": 1, "frameRate": 60,
                "reduceMotion": "still", "lowPower": "still", "stillTime": 1, "scaling": "fill" },
  "controls": {
    "parameters": [ { "id": "accent", "name": "Accent colour", "type": "color", "default": "#2EC4B6" },
                    { "id": "speed", "name": "Speed", "type": "scalar", "default": 1, "min": 0.25, "max": 4 } ],
    "triggers":   [ { "id": "app-play", "event": "app.play", "actions": [ {"command": "seek", "time": 0}, {"command": "play"} ] } ]
  },
  "requires": { "engineVersion": 1, "features": ["scene3d", "video", "parameters", "triggers"],
                "targets": ["macos.center", "macos.embedded", "ios.embedded"] }
}
```

| Field | Rule |
|---|---|
| `format` / `formatVersion` | exact identifier; a higher version is refused ("update to use it"), never guessed at |
| `id` | UUID; **stable**: Animation Studio uses the project id, so every export of a project is a version of one package |
| `version` | `major.minor.patch`; Studio raises the patch number on each export |
| `assets[].id` | stable, `[A-Za-z0-9_-]{1,80}`, unique; Studio keeps object and asset ids across saves and exports |
| `assets[].file` | relative, `/`-separated, ≤ 4 plain components (no `.`/`..`, nothing hidden, no `\` or `:`), never a symlink, must resolve inside the folder |
| `assets[].bytes`, `sha256` | required; both are checked before use (scenes always; media on import/download and by `verify`) |
| `assets[].dependencies` | ids that must exist; no cycles; a scene must list every video/image it shows |
| `assets[].kind` | `scene` (`.json`), `video` (`.mp4 .m4v .mov`), `image` (`.png .jpg .jpeg`) — checked by extension **and** content |
| `entry` | a `scene`, or a `video` for video-only packages |
| `playback` | duration 0–600 s, rate 0–8, frameRate 1–240, stillTime within the duration; policies as in pack v1 |
| `controls` | declarative only — see below |
| `requires.engineVersion` | higher than the player's → refused |
| `requires.features`, `targets` | derived by the exporter from the content and its compatibility check |
| unknown keys | ignored (additive changes within version 1) |

**Every file in the folder must be listed.** An undeclared file (a script, a library, anything) makes the whole
package invalid. `.DS_Store` is ignored.

### Limits (`PackageLimits`)

manifest 1 MB · scene 8 MB · image 64 MB · video 2 GB · package 4 GB · 256 assets · 1 000 objects · 50 000 keyframes
· 600 s · 8192 px per side · 16 lights · path depth 4.

## Scene document (`com.hakmicapitalgroup.animation-scene` v1)

Objects (`nodes`) with a stable `id`, `name`, optional `parent`, `geometry` (`box`, `sphere`, `cylinder`, `cone`,
`torus`, `plane`, `videoPlane`, `imagePlane` with an `asset`), `material` (`color`, `metalness`, `roughness`,
`emission`), `transform` (`position` m, `rotation` Euler degrees in SceneKit's convention, `scale`), `opacity`,
`visible`; plus `camera`, `lights`, `background` (colour, optional video/image asset), `duration`, `frameRate`.

`tracks` animate `transform.position|rotation|scale`, `opacity`, `material.color` or `visible` with keyframes
`{time, value, easing}`; easing (`linear`, `step`, `easeIn`, `easeOut`, `easeInOut`) applies to the segment that
starts at the keyframe. Values hold before the first and after the last keyframe.

`bindings` let a declared parameter drive a property: a `color` parameter → `material.color` of an object, a `scalar`
parameter → `opacity`, or `playback.rate` (no object).

## Controls: declarative, never code

Commands: `play`, `pause`, `stop`, `seek {time}`, `setLoop {loop}`, `setRate {rate}`, `setParameter {parameter, value}`.
There is no command, value or field that names a script, URL, shell, library, shader source or expression.

Triggers map an **event** to a list of commands (1–32):

| Event | Raised by |
|---|---|
| `package.loaded` | the player, once after loading |
| `timeline.ended`, `timeline.looped` | the engine |
| `app.<name>`, `host.<name>` | the host application (`player.trigger("app.play")`) — hosts cannot raise `package.*` or `timeline.*` |

Commands from triggers and from hosts are validated against the package: unknown parameters, wrong value types,
seek times outside the duration and rates outside 0–8 are refused; numbers are clamped to declared `min`/`max`.

## Versioning

Additive changes keep `formatVersion: 1`; anything an older player could misplay raises it (refused by older readers).
The scene document and the engine feature level version independently.

## Tools

```bash
cd Packages/HCGAnimationKit && swift build -c release --product hcganim
```

```bash
.build/release/hcganim validate ../../Samples/HCGOrbit.hcganim
```

`hcganim validate | info | compat | eval <pkg> <seconds> [param=value] | sample-project | import | export | server …`
(header of `Sources/hcganim/main.swift`).
