//
//  StudioSelfTest.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  Runs the vertical slice in the real app, through the same model calls the UI makes, with the real window and
//  viewport: create a 3D scene, animate it, preview it, import a video, save, reopen, check compatibility, export.
//  Writes a JSON report and viewport frames; exits 0 only if every check passed.
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPlayer
import HCGStudioCore
import SceneKit

@MainActor
enum StudioSelfTest {
    struct Check: Encodable { var name: String; var ok: Bool; var detail: String }

    static func run(model: StudioModel, arguments args: [String]) async -> Int32 {
        func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let out = URL(fileURLWithPath: arg("--out") ?? NSTemporaryDirectory() + "studio-self-test")
        try? FileManager.default.removeItem(at: out)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var checks: [Check] = []
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(Check(name: name, ok: ok, detail: detail))
            print("\(ok ? "PASS" : "FAIL") \(name) — \(detail)")
        }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

        // Window up.
        for _ in 0..<50 where Viewport.current == nil { await wait(0.1) }
        NSApp.activate(ignoringOtherApps: true)
        await wait(0.5)
        check("Main window and 3D viewport are on screen", Viewport.current?.window?.isVisible == true,
              "window: \(NSApp.windows.first?.title ?? "none")")

        // 1. Create a simple animated 3D scene.
        model.newProject()
        model.edit { $0.name = "Self Test Scene" }
        model.addObject(.box)
        let box = model.selection ?? ""
        model.addObject(.sphere)
        let sphere = model.selection ?? ""
        model.edit { $0.updateObject(sphere) { $0.transform.position = Vec3(1.6, 0, 0); $0.material.color = RGBAColor(hex: "#2EC4B6")! } }
        model.edit { $0.setParent(sphere, to: box) }
        model.addObject(.plane)
        model.selection = box
        model.transport.time = 0
        model.keyCurrent(box, .rotation)
        model.keyCurrent(box, .position)
        model.transport.time = 2
        model.setValue(box, .rotation, .vector(Vec3(0, 180, 30)))     // auto-key (animated)
        model.setValue(box, .position, .vector(Vec3(0, 0.8, 0)))
        model.transport.time = 4
        model.setValue(box, .rotation, .vector(Vec3(0, 360, 0)))
        model.setValue(box, .position, .vector(Vec3(0, 0, 0)))
        model.edit { $0.updateObject(box) { $0.material.color = RGBAColor(hex: "#E8B23A")! } }
        let tracks = model.project.scene.tracks(for: box)
        check("Objects created and animated with keyframes",
              model.project.scene.nodes.count == 3 && tracks.count == 2 && tracks.allSatisfy { $0.keyframes.count == 3 },
              "\(model.project.scene.nodes.count) objects, \(tracks.count) tracks, keyframes \(tracks.map { $0.keyframes.map(\.time) })")
        let mid = SceneEvaluator.evaluate(model.project.scene, at: 1).nodes[box]
        check("Engine evaluates the timeline (rotation at 1 s is halfway to 180°)", abs((mid?.rotation.y ?? 0) - 90) < 0.001,
              "rotation at 1 s = \(mid?.rotation.components ?? [])")

        // 2. The viewport shows the animation.
        model.transport.time = 0
        await wait(0.6)
        let f0 = Viewport.current?.snapshotCGImage()
        model.transport.time = 1
        await wait(0.6)
        let f1 = Viewport.current?.snapshotCGImage()
        let diff = ImageDiff.fraction(f0, f1)
        save(f0, out.appendingPathComponent("viewport-0s.png")); save(f1, out.appendingPathComponent("viewport-1s.png"))
        check("Viewport redraws the scene as the playhead moves", diff > 0.003, String(format: "%.2f%% of pixels changed between 0 s and 1 s", diff * 100))

        // 3. Preview playback.
        model.transport.stop()
        model.transport.play()
        await wait(1.2)
        let t1 = model.transport.time
        model.transport.pause()
        await wait(0.4)
        let t2 = model.transport.time
        check("Preview playback advances and pauses", t1 > 0.8 && t1 < 1.8 && t1 == t2, String(format: "after 1.2 s: %.2f s; paused: %.2f s", t1, t2))

        // 4. 2D media in the 3D scene.
        if let media = arg("--media") {
            let id = model.importMedia(URL(fileURLWithPath: media), addToScene: true)
            let a = id.flatMap { model.project.asset($0) }
            check("Video imported and placed on a plane", a?.kind == .video && model.project.scene.nodes.contains { $0.geometry?.asset == id },
                  "\(a?.name ?? "-") \(Int(a?.media?.width ?? 0))×\(Int(a?.media?.height ?? 0)) \(a?.media?.duration ?? 0) s codec \(a?.media?.codec ?? "?")")
            // The video must actually be drawn on its plane: sample the pixels where the plane's centre projects.
            if let planeID = model.selection, let v = Viewport.current {
                model.edit { $0.updateObject(planeID) { $0.transform.position = Vec3(0, 0.3, 0.8) } } // in front
                model.transport.stop()
                model.transport.play()
                await wait(2.0)
                model.transport.pause()
                await wait(0.3)
                let img = v.snapshotCGImage()
                save(img, out.appendingPathComponent("viewport-video-plane.png"))
                let node = v.scene?.rootNode.childNode(withName: planeID, recursively: true)
                let p = node.map { v.projectPoint($0.worldPosition) }
                let spread = ImageDiff.patchSpread(img, viewSize: v.bounds.size, at: p.map { CGPoint(x: $0.x, y: $0.y) })
                check("Video frames are drawn on the video plane", spread > 12,
                      String(format: "colour spread %.1f in a patch at the plane's centre (uniform colour = not drawn)", spread))
            }
        }

        // 5. Save and reopen.
        let projectURL = out.appendingPathComponent("Self Test Scene.hcgstudio")
        let saved = model.saveAs(to: projectURL)
        let before = model.project
        do {
            var reopened = try ProjectStore.open(projectURL)
            reopened.modified = before.modified
            var b = before; b.modified = reopened.modified
            check("Project saved and reopened identically", saved && reopened == b, "\(projectURL.lastPathComponent), \(before.assets.count) asset(s)")
            model.open(projectURL)
            check("Reopened in the editor", model.project.scene.nodes.count == before.scene.nodes.count && !model.dirty && !model.isDraft,
                  "\(model.project.scene.nodes.count) objects")
        } catch {
            check("Project saved and reopened identically", false, "\(error)")
        }

        // 6. Compatibility before export.
        let pre = model.preflight()
        let status = Dictionary(uniqueKeysWithValues: pre.reports.map { ($0.target, $0.status) })
        check("Target compatibility shown before export",
              status[.macosCenter] == .supported && status[.macosEmbedded] == .supported && status[.iosEmbedded] == .limited && pre.canExport,
              pre.reports.map { "\($0.target.rawValue)=\($0.status.rawValue)" }.joined(separator: ", "))

        // 7. Export (with a rendered poster), validate, export again.
        let pkgURL = out.appendingPathComponent("Self Test Scene.hcganim")
        let pkg = model.export(to: pkgURL)
        if let pkg {
            let verified = try? PackageReader.load(folder: pkgURL)
            check("Package exported and validated (all SHA-256)", verified != nil && pkg.manifest.version == "1.0.0" && pkg.manifest.poster != nil,
                  "\(pkg.manifest.assets.count) assets, \(pkg.manifest.totalBytes) bytes, features \(pkg.manifest.requires.features.map(\.rawValue))")
            if let img = HCGAnimationPlayerView.renderImage(of: pkg, at: 1, size: CGSize(width: 960, height: 540)) {
                save(img, out.appendingPathComponent("package-offscreen-1s.png"))
            }
            let again = model.export(to: pkgURL)
            check("Re-export keeps the package id and raises the version",
                  again?.manifest.id == pkg.manifest.id && again?.manifest.version == "1.0.1",
                  "\(pkg.manifest.version) → \(again?.manifest.version ?? "-") (id \(pkg.manifest.id))")
        } else {
            check("Package exported and validated (all SHA-256)", false, model.banner?.text ?? "export failed")
        }

        let report = ["app": "Animation Studio ⭐", "passed": checks.allSatisfy(\.ok) ? "yes" : "no"]
        struct Report: Encodable { var info: [String: String]; var checks: [Check] }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(Report(info: report, checks: checks)) {
            try? d.write(to: URL(fileURLWithPath: arg("--report") ?? out.appendingPathComponent("studio-self-test.json").path))
        }
        print("Animation Studio self-test: \(checks.filter(\.ok).count)/\(checks.count) passed")
        return checks.allSatisfy(\.ok) ? 0 : 1
    }

    static func save(_ img: CGImage?, _ url: URL) {
        guard let img, let d = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return }
        try? d.write(to: url)
    }
}

enum ImageDiff {
    /// Fraction of sampled pixels whose colour differs noticeably between two images of the same size.
    static func fraction(_ a: CGImage?, _ b: CGImage?) -> Double {
        guard let a, let b, let da = rgba(a), let db = rgba(b, width: a.width, height: a.height) else { return 0 }
        var changed = 0, total = 0
        var i = 0
        while i + 3 < da.count && i + 3 < db.count {
            let d = abs(Int(da[i]) - Int(db[i])) + abs(Int(da[i + 1]) - Int(db[i + 1])) + abs(Int(da[i + 2]) - Int(db[i + 2]))
            if d > 24 { changed += 1 }
            total += 1
            i += 16 // every 4th pixel
        }
        return total == 0 ? 0 : Double(changed) / Double(total)
    }

    /// Standard deviation of brightness in a 41×41 px patch around a point given in view coordinates (origin
    /// bottom-left, as SceneKit projects). 0 for a uniform colour.
    static func patchSpread(_ img: CGImage?, viewSize: CGSize, at point: CGPoint?) -> Double {
        guard let img, let point, viewSize.width > 0, let px = rgba(img) else { return 0 }
        let sx = Double(img.width) / Double(viewSize.width), sy = Double(img.height) / Double(viewSize.height)
        let cx = Int(Double(point.x) * sx), cy = img.height - Int(Double(point.y) * sy)
        var values: [Double] = []
        for y in max(cy - 20, 0)..<min(cy + 21, img.height) {
            for x in max(cx - 20, 0)..<min(cx + 21, img.width) {
                let i = (y * img.width + x) * 4
                values.append(0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2]))
            }
        }
        guard !values.isEmpty else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
    }

    static func rgba(_ img: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8]? {
        let w = width ?? img.width, h = height ?? img.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return data
    }
}

extension SCNView {
    /// The current frame as a CGImage.
    func snapshotCGImage() -> CGImage? {
        let img: NSImage = self.snapshot()
        var r = CGRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }
}
