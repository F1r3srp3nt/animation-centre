# Architecture — Animation Studio ⭐ and Animation Center - macOS

Two connected HCG products, one shared format and one shared player:

| Product | Owns | Does not own |
|---|---|---|
| **Animation Studio ⭐** (`Apps/AnimationStudio`) | creative projects (`.hcgstudio`), editing, the asset library, scene hierarchy, 3D viewport, inspector, keyframe timeline, scene previews, export of versioned packages, the HCG Server panel | desktop playback, system surfaces |
| **Animation Center - macOS** (`Apps/HCGAnimationCenter`) | local playback library, previews, animated desktop on all or chosen displays, pause/resume/stop, Reduce Motion / Low Power / heat handling, the capability report; the existing video-pack editor and catalog | creative editing of 3D scenes |
| **HCGAnimationPlayer** (SDK, `Packages/HCGAnimationKit`) | playback inside any HCG app (AppKit view, SwiftUI view, iOS view), declarative triggers and parameters | editor UI |
| **HCG Server** (separate repository) | approved storage, verified transfer between devices (existing v1 file contract) | identity, roles, App Access |
| **HCG Connect + central ERP** | identity, roles, App Access and permissions | — |

Everything works offline: creation, saving, exporting, importing, previewing, desktop playback and embedded playback
never need a network. HCG Server is used only when the user connects the Studio panel (or `hcganim server`) to it.

## Layers

```
 Animation Studio ⭐ (SwiftUI)      Animation Center - macOS (SwiftUI/AppKit)     HCG Embed Demo / any HCG app
        │                                   │                                          │
        ├───────────────┬───────────────────┴──────────────┬───────────────────────────┘
        │               │                                  │
 HCGStudioCore   HCGServerTransfer                 HCGAnimationPlayer  ← platform adapters
 (project model,  (HCG Server v1 file contract:     • SceneKit scene adapter (macOS + iOS)
  edits, export)   verified up/download)            • video adapter = HCGPackPlayer (macOS, AVFoundation + C layout)
        │               │                           • SwiftUI wrapper, conditions observer, capability probe
        └───────┬───────┘                                  │
                │                                          │
         HCGAnimationEngine  ← renderer-independent: timeline evaluation, playback/control state machine,
                │              triggers, parameters, fallback policies (RenderPolicy from pack v1)
         HCGAnimationFormat  ← package v1: manifest, scene document, validation, writer, compatibility
                │
         HCGAnimationPack + HCGBackgroundCore  ← existing: pack v1 (.hcgpack), preset v1, SHA-256, C rules from
                                                 the iOS Animation Center project (vendored unmodified)
```

`HCGAnimationFormat`, `HCGAnimationEngine`, `HCGStudioCore` and `HCGServerTransfer` are Foundation-only and are built
and tested on Linux in CI (56 tests). Rendering/playback (`HCGAnimationPlayer`) is separate from every editor UI and
is what other HCG applications embed.

## Stack choice

- **Swift + SwiftUI/AppKit**, macOS 14+: the existing Animation Center code (Swift, SwiftUI, AppKit, AVFoundation) and
  the iOS project's C core are reused directly; HCG Server already ships a Swift client style; HCG Executable Maker
  packages Swift apps.
- **Video**: AVFoundation through the existing `HCGPackPlayer` (layout by the shared C rules, still-frame fallback).
- **3D**: a SceneKit adapter first. SceneKit is soft-deprecated by Apple since the 26 SDKs (maintenance mode, still
  supported — see [MACOS-SYSTEM-SURFACES.md](MACOS-SYSTEM-SURFACES.md)); it was chosen because it runs on macOS 14
  and iOS, renders offscreen for the automated pixel checks and needs no new minimum OS. Only
  `HCGAnimationPlayer/SceneKitAdapter.swift` knows SceneKit; the engine produces plain values, so a RealityKit adapter
  can replace it without touching the format, engine, Studio or Center.

## Reuse of the existing iOS product and pack v1

The iOS project (`HCG-Jailbreak-Research/HCGAnimationCenter`, branch `claude/stoic-gates-07elp7`) is not modified.
Reused as-is:

| From | Used for |
|---|---|
| `HCGBackgroundCore.c` (vendored, checksums enforced) | video layout (fill/fit/crop) in every video player |
| Preset v1 policies (`still`/`play`/`system`) | `playback.reduceMotion` / `playback.lowPower` in packages, same strings |
| `RenderPolicy` (pack v1) | the engine's fallback decision for scenes and videos |
| `PackError` codes 1–23 | the same codes; packages add 30–34 |
| `JSONValue` canonical writer, `Checksum` (CryptoKit / portable SHA-256) | manifests, scenes, projects; all hashes |
| `PackPlayerView` | video-only packages in Center, the SDK and on the desktop |
| Desktop window rules (`DesktopWindow`) | the package desktop player uses the same level/Spaces/restore rules |

Pack v1 (`.hcgpack`, video placements) stays fully supported in Center (its editor, catalog, desktop player and
self-test are unchanged). The two desktop players never run at the same time.

## The vertical slice and where it is verified

| Step | Code | Verified by |
|---|---|---|
| 1. Create an animated 3D scene | Studio: `StudioModel`, `Viewport`, `Panels` → `HCGStudioCore` edits | CI `pipeline`: Studio self-test (objects, keyframes, viewport pixels change, preview plays) |
| 2. Save and reopen | `ProjectStore.save/open` (hash-checked assets) | Linux tests + Studio self-test |
| 3. Export a package | `PackageExporter` → `PackageWriter` (validated before it becomes visible) | Linux tests + Studio self-test + `hcganim validate` |
| 4. Open and play in Center | `PackageLibrary`, `PackagesView`, `SceneDesktopPlayer` | CI `pipeline`: Center package self-test on Studio's export, desktop screenshots |
| 5. Embed and trigger from a button | `Samples/EmbedDemo` → `HCGAnimationPlayerView.trigger("app.play")` | CI `pipeline`: embed demo self-check (real `NSButton.performClick`) |
| Video wallpaper | `PackageLibrary.importVideo` → video-only package → `SceneDesktopPlayer` | Center package self-test |
| HCG Server transfer | `HCGServerTransfer` | `scripts/hcg-server-e2e.sh` against a real `hcg-agent` ([evidence](evidence/hcg-server-e2e-linux.txt)) |

## Later capabilities (planned, not built)

- **Remote rendering**: HCG Server has no render-job contract (its Build Host `hcg.buildhost/1` is for code builds).
  Proposed contract and prerequisites: [HCG-SERVER-INTEGRATION.md](HCG-SERVER-INTEGRATION.md#remote-rendering).
- **RealityKit adapter** replacing SceneKit; **iOS adapter on devices** (compiled in CI, not run); video-only
  packages on iOS (via HCGBackgroundKit).
- **Screen saver module** (`.saver`, ScreenSaver framework) playing a package — public API, separate restore tests.
- **Studio**: undo/redo, on-canvas transform gizmos, multiple scenes per project, imported 3D models (USDZ),
  curve editor; an `.hcgpack` → package converter.
- **Center**: a different package per display (today: one package on all or on one chosen display).
