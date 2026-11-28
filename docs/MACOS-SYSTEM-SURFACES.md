# macOS system surfaces: what Animation Center - macOS can and cannot do

Checked against Apple's developer documentation on **2026-11-28** (macOS 26 SDK; the docs already list macOS 27 MDM
keys). Each row says whether a capability is **public API**, **configuration-profile (MDM) only**, or has **no public
API**. Anything not found in the documentation is said to be not found. Forum statements by Apple engineers are marked
as such; they are not documentation.

| Surface | Status | What Animation Center - macOS does | Sources |
|---|---|---|---|
| **Animated desktop** (video or 3D behind the icons) | Public API, low level: borderless windows at `CGWindowLevelForKey(.desktopWindow)` with `.canJoinAllSpaces` + `.stationary` | **Implemented.** One window per display, ignores the mouse, joins every Space. The system wallpaper is never modified; Stop closes the windows and the untouched wallpaper shows again. | [CGWindowLevelForKey](https://developer.apple.com/documentation/coregraphics/cgwindowlevelforkey(_:)), [desktopWindow](https://developer.apple.com/documentation/coregraphics/cgwindowlevelkey/desktopwindow), [canJoinAllSpaces](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallspaces), [stationary](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/stationary) |
| **System wallpaper (still image)** | Public API: `NSWorkspace.setDesktopImageURL(_:for:options:)`, per screen, still image files; options `imageScaling`, `allowClipping`, `fillColor` | **Not used.** Setting it changes user state; Animation Center keeps "stop = clean restore". An Apple Frameworks Engineer (forums, Jun 2026): "There is currently no API to allow setting desktop images for all spaces on a screen." | [setDesktopImageURL](https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:)), [forum 834630](https://developer.apple.com/forums/thread/834630) |
| **Lock Screen / login window image or video** | **No public API** found. The only documented custom login-window UI is an Authorization plug-in view (`SFAuthorizationPluginView`), which is credential UI, not a wallpaper API. On macOS 14+ the Lock Screen follows the desktop wallpaper (Apple user guide; the developer docs do not describe it) | **Not implemented and not simulated.** Animation Center never draws a fake lock screen. Its desktop windows are paused while the screen is locked. The capability report states "Lock Screen: no public API". | [SFAuthorizationPluginView](https://developer.apple.com/documentation/securityinterface/sfauthorizationpluginview) |
| Login window picture / wallpaper lock | **Profile only**: `com.apple.desktop` `override-picture-path` ("this picture is always locked"); restriction `allowWallpaperModification` | Not used (central device-management configuration is out of scope for this app). | [desktop payload](https://developer.apple.com/documentation/devicemanagement/desktop), [restrictions](https://developer.apple.com/documentation/devicemanagement/restrictions) |
| Lock Screen message | **Profile only**: `com.apple.loginwindow` `LoginwindowText` (text only) | Not used. | [loginwindow payload](https://developer.apple.com/documentation/devicemanagement/loginwindow) |
| **Screen saver** | Public API, not deprecated: ScreenSaver framework (`ScreenSaverView`, `.saver` bundle in `Library/Screen Savers`, arm64 + x86_64). Profile keys `com.apple.screensaver` (`moduleName`, `idleTime`, `askForPassword`). Apple DTS (forums, 2024): the legacy screen saver API "relies on a complicated compatibility shim, and that's a source of ongoing problems"; (Aug 2025) a new extension-based API "won't happen in macOS 26". No video- or Aerial-specific public API found | **Planned, not built** (see ARCHITECTURE.md, later work). A screen saver is *not* the Lock Screen: it runs before the password prompt and is replaced by the system Lock Screen when the user wakes the Mac. | [ScreenSaver](https://developer.apple.com/documentation/screensaver), [ScreenSaverView](https://developer.apple.com/documentation/screensaver/screensaverview), [screensaver payload](https://developer.apple.com/documentation/devicemanagement/screensaver), [forum 738547](https://developer.apple.com/forums/thread/738547), [forum 787444](https://developer.apple.com/forums/thread/787444) |
| Hardware video decode check | Public API: `VTIsHardwareDecodeSupported(_:)` (macOS 10.13+) | Used by the capability report (H.264, HEVC). | [VTIsHardwareDecodeSupported](https://developer.apple.com/documentation/videotoolbox/vtishardwaredecodesupported(_:)) |
| Low Power Mode / Reduce Motion / thermal state | Public API: `ProcessInfo.isLowPowerModeEnabled` (macOS 12+), `NSWorkspace.accessibilityDisplayShouldReduceMotion`, `ProcessInfo.thermalState` | Used by every player (desktop, preview, embedded): still frame or pause according to the package's policies. | [isLowPowerModeEnabled](https://developer.apple.com/documentation/foundation/processinfo/islowpowermodeenabled), [accessibilityDisplayShouldReduceMotion](https://developer.apple.com/documentation/appkit/nsworkspace/accessibilitydisplayshouldreducemotion), [thermalState](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property) |

## SceneKit (the first 3D renderer adapter)

Apple's SceneKit page: "SceneKit is deprecated, use RealityKit instead" (WWDC25 session 288: "a soft deprecation …
existing applications that use SceneKit will continue to work", "maintenance mode", "no plan to hard deprecate").
`SCNRenderer` (offscreen rendering, `snapshot(atTime:with:antialiasingMode:)`) is still documented.

Why it is still the first adapter: it runs on macOS 14 (this product's minimum) and iOS, renders offscreen for the
automated pixel checks, and needs no new minimum OS. Why that is safe: the engine (`HCGAnimationEngine`) evaluates
scenes without any renderer, and SceneKit is used only in `HCGAnimationPlayer/SceneKit*`. A RealityKit adapter is
the planned replacement (ARCHITECTURE.md, later work). Sources: [SceneKit](https://developer.apple.com/documentation/scenekit),
[SCNRenderer](https://developer.apple.com/documentation/scenekit/scnrenderer), [WWDC25-288](https://developer.apple.com/videos/play/wwdc2025/288/).

## Not found in the documentation

Lock Screen effects of `setDesktopImageURL`; a "show on all Spaces" wallpaper option; how `legacyScreenSaver`
hosting works; screen saver ordering relative to the Lock Screen; any login-window picture key besides
`override-picture-path`. support.apple.com could not be fetched from the build session.
