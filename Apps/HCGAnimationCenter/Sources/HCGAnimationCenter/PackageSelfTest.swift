//
//  PackageSelfTest.swift
//  Animation Center - macOS — Hakmi Capital Group
//
//  `--self-test-packages --package P.hcganim [--video clip.mp4] --out DIR [--report file.json] [--ignore-reduce-motion]`
//
//  Opens an animation package (e.g. the one Animation Studio ⭐ just exported) in the real app and checks: import
//  with validation, preview playback and pause, host triggers, desktop playback on every display and on one
//  display, pausing for a locked screen and Reduce Motion, Stop restoring the desktop, a video file as desktop
//  wallpaper, only one desktop player at a time, and the capability report. Exits 0 only if all checks pass.
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGAnimationPlayer

@MainActor
enum PackageSelfTest {
    struct Check: Encodable { var name: String; var ok: Bool; var detail: String }

    static func run(arguments args: [String]) async -> Int32 {
        func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let out = URL(fileURLWithPath: arg("--out") ?? NSTemporaryDirectory() + "center-package-self-test")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var checks: [Check] = []
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(Check(name: name, ok: ok, detail: detail))
            print("\(ok ? "PASS" : "FAIL") \(name) — \(detail)")
        }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        let model = AppModel.shared
        if args.contains("--ignore-reduce-motion") { model.monitor.overrideReduceMotion = false }
        model.loadLibrary()

        // 1. Import (validated) and preview.
        guard let pkgPath = arg("--package") else { print("--package is required"); return 2 }
        var item: PackageItem?
        do {
            item = try model.packages.importPackage(URL(fileURLWithPath: pkgPath))
            check("Package imported after full validation", true,
                  "\(item!.name) \(item!.package.manifest.version) by \(item!.package.manifest.generator.app), \(item!.package.manifest.assets.count) assets")
        } catch {
            check("Package imported after full validation", false, error.localizedDescription)
        }
        guard let item else { return finish(checks, out, arg("--report")) }
        AppDelegate.shared?.showPackages()
        model.packages.selectedID = item.id
        await wait(2.5)
        let preview = model.packagePreview
        guard let pv = preview.view else {
            check("Preview player is on screen", false, "no preview view")
            return finish(checks, out, arg("--report"))
        }
        if args.contains("--ignore-reduce-motion") { pv.ignoreReduceMotion = true }
        preview.send(.play)
        let f0 = pv.renderedFrames
        let a = pv.snapshot()
        await wait(1.5)
        let b = pv.snapshot()
        check("Preview plays the package", pv.status.state == .playing && pv.renderedFrames - f0 > 20,
              "\(pv.status.summary), \(pv.renderedFrames - f0) frames in 1.5 s")
        let moved = ImageCompare.fraction(a, b)
        check("Preview picture moves", moved > 0.003, String(format: "%.2f%% of pixels changed", moved * 100))
        save(b, out.appendingPathComponent("center-preview.png"))
        preview.send(.pause)
        await wait(0.3)
        let fp = pv.renderedFrames
        await wait(0.8)
        check("Pause stops rendering", pv.status.state == .paused && pv.renderedFrames - fp <= 2, "\(pv.status.summary)")
        let n = preview.trigger("app.play")
        await wait(0.6)
        check("Host trigger app.play restarts playback", n == 1 && pv.status.state == .playing, "\(n) trigger(s); \(pv.status.summary)")

        // 2. Desktop on every display.
        let screens = NSScreen.screens.count
        model.applyPackageToDesktop(item)
        await wait(2.0)
        let sd = model.sceneDesktop
        let level = DesktopWindow.desktopLevel
        let windows = Array(sd.windows.values)
        let framesBefore = windows.map(\.player.renderedFrames)
        await wait(1.5)
        let advancing = zip(windows, framesBefore).allSatisfy { $0.player.renderedFrames - $1 > 10 }
        check("Desktop: one window per display at the desktop level, rendering", windows.count == screens && windows.allSatisfy {
            $0.level == level && $0.isVisible && $0.ignoresMouseEvents && $0.collectionBehavior.contains(.canJoinAllSpaces)
        } && advancing, sd.windowSummaries.joined(separator: "; "))
        check("Desktop: 3D frame rate is capped at 30 fps", windows.allSatisfy { $0.player.preferredFramesPerSecond == 30 },
              "frames in 1.5 s: \(zip(windows, framesBefore).map { $0.player.renderedFrames - $1 })")
        check("Desktop status", sd.statusText.hasPrefix("Playing on"), sd.statusText)

        // 3. Suspension (screen locked) and Reduce Motion stop rendering; resume restarts it.
        model.monitor.suspend(.screenLocked)
        await wait(0.5)
        let fl = windows.map(\.player.renderedFrames)
        await wait(1.0)
        check("Locked screen pauses desktop rendering", zip(windows, fl).allSatisfy { $0.player.renderedFrames - $1 <= 2 },
              sd.statusText)
        model.monitor.resume(.screenLocked)
        model.monitor.overrideReduceMotion = true
        await wait(0.5)
        let fr = windows.map(\.player.renderedFrames)
        await wait(1.0)
        let still = windows.allSatisfy { if case .still = $0.player.status.mode { return true } else { return false } }
        check("Reduce Motion shows the still frame (no rendering)", still && zip(windows, fr).allSatisfy { $0.player.renderedFrames - $1 <= 2 },
              sd.statusText)
        model.monitor.overrideReduceMotion = args.contains("--ignore-reduce-motion") ? false : nil
        await wait(1.0)
        check("Playback resumes after unlock / Reduce Motion off", sd.statusText.hasPrefix("Playing"), sd.statusText)

        // 4. One chosen display only.
        if let first = NSScreen.screens.first?.displayID {
            sd.displays = .only([first])
            await wait(0.8)
            check("Desktop on a chosen display only", sd.windows.count == 1 && sd.windows[first] != nil, sd.windowSummaries.joined(separator: "; "))
            sd.displays = .all
        }

        // 5. Stop restores the desktop.
        model.stopDesktop()
        await wait(0.5)
        let ours = NSApp.windows.filter { $0.title == "Animation Center - macOS Desktop" && $0.isVisible }
        check("Stop closes every desktop window (system wallpaper never changed)", sd.windows.isEmpty && ours.isEmpty && !sd.isActive,
              "\(ours.count) visible desktop windows left")

        // 6. A video file as desktop wallpaper.
        if let video = arg("--video") {
            do {
                let v = try await model.packages.importVideo(URL(fileURLWithPath: video))
                check("Video imported as a validated video package", v.package.isVideoOnly && v.package.manifest.poster != nil,
                      "\(v.name): \(v.package.manifest.assets.map { "\($0.kind.rawValue) \($0.media.map { "\(Int($0.width))x\(Int($0.height))" } ?? "")" })")
                model.applyPackageToDesktop(v)
                await wait(2.5)
                let ws = Array(sd.windows.values)
                let t0 = ws.map { $0.player.videoTime ?? -1 }
                await wait(1.5)
                let t1 = ws.map { $0.player.videoTime ?? -1 }
                check("Video wallpaper plays on every display", ws.count == screens && zip(t0, t1).allSatisfy { $1 > $0 + 0.5 }
                      && ws.allSatisfy { $0.player.isVideoOnScreen },
                      "video time \(t0.map { String(format: "%.2f", $0) }) → \(t1.map { String(format: "%.2f", $0) })")
                sd.scaling = .fit
                await wait(0.5)
                check("Scaling can be changed while playing", ws.allSatisfy { $0.player.videoScaling == .fit }, "fit")
                sd.pause()
                await wait(0.4)
                let p0 = ws.map { $0.player.videoTime ?? -1 }
                await wait(1.0)
                let p1 = ws.map { $0.player.videoTime ?? -1 }
                check("Pause holds the video", zip(p0, p1).allSatisfy { abs($1 - $0) < 0.05 }, sd.statusText)
                sd.resume()
            } catch {
                check("Video imported as a validated video package", false, error.localizedDescription)
            }
        }

        // 7. Only one desktop player at a time.
        if let sample = model.items.first {
            model.selectedID = sample.id
            model.applySelectedToDesktop()
            await wait(1.0)
            let packStopped = !sd.isActive
            model.applyPackageToDesktop(item)
            await wait(1.0)
            check("Video packs and animation packages never share the desktop", packStopped && !model.desktop.status.isActive && sd.isActive,
                  "pack desktop: \(model.desktop.status.label); package desktop: \(sd.statusText)")
            model.stopDesktop()
        }

        // 8. Capability report.
        let report = CapabilityReport.current()
        try? report.jsonData().write(to: out.appendingPathComponent("capability-report.json"))
        let lock = report.features.first { $0.id == "lockScreen" }
        check("Capability report is honest about the Lock Screen", lock?.status == .unsupported && report.displays.count == screens,
              "\(report.macOS), \(report.model), \(report.displays.count) display(s), lock screen: \(lock?.status.rawValue ?? "?")")

        return finish(checks, out, arg("--report"))
    }

    static func finish(_ checks: [Check], _ out: URL, _ reportPath: String?) -> Int32 {
        struct Report: Encodable { var app: String; var passed: Bool; var checks: [Check]; var events: String }
        let events = (try? String(contentsOf: AppModel.shared.paths.eventLog, encoding: .utf8)) ?? ""
        let r = Report(app: "Animation Center - macOS", passed: !checks.isEmpty && checks.allSatisfy(\.ok), checks: checks,
                       events: String(events.suffix(6000)))
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(r) {
            try? d.write(to: reportPath.map { URL(fileURLWithPath: $0) } ?? out.appendingPathComponent("center-package-self-test.json"))
        }
        print("Animation Center - macOS package self-test: \(checks.filter(\.ok).count)/\(checks.count) passed")
        return r.passed ? 0 : 1
    }

    static func save(_ img: CGImage?, _ url: URL) {
        guard let img, let d = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return }
        try? d.write(to: url)
    }
}

enum ImageCompare {
    static func fraction(_ a: CGImage?, _ b: CGImage?) -> Double {
        guard let a, let b else { return 0 }
        let w = a.width, h = a.height
        func px(_ i: CGImage) -> [UInt8] {
            var d = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            return d
        }
        let x = px(a), y = px(b)
        var changed = 0, total = 0, i = 0
        while i + 2 < x.count {
            if abs(Int(x[i]) - Int(y[i])) + abs(Int(x[i + 1]) - Int(y[i + 1])) + abs(Int(x[i + 2]) - Int(y[i + 2])) > 24 { changed += 1 }
            total += 1
            i += 16
        }
        return total == 0 ? 0 : Double(changed) / Double(total)
    }
}
