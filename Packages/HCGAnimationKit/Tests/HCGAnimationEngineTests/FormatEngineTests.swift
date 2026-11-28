import Foundation
import XCTest
@testable import HCGAnimationFormat
import HCGAnimationEngine
import HCGStudioCore
import HCGAnimationPack

func tempDir(_ name: String = UUID().uuidString) -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("hcganim-tests-\(name)", isDirectory: true)
    try? FileManager.default.removeItem(at: u)
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// Bytes that pass the ISO-BMFF sniff (the format does not decode media).
func fakeMP4(_ size: Int = 4096) -> Data {
    var d = Data([0, 0, 0, 0x18]) + Data("ftypmp42".utf8)
    d.append(Data(repeating: 1, count: size - d.count))
    return d
}

let fixedDate = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!

/// Saves the sample project with one imported video on a video plane, then exports it.
func makeExported(_ dir: URL) throws -> (StudioProject, URL, AnimationPackage) {
    var p = SampleProjects.orbit()
    let projectURL = dir.appendingPathComponent("Orbit.hcgstudio")
    try ProjectStore.save(p, to: projectURL)
    let clip = dir.appendingPathComponent("clip.mp4")
    try fakeMP4().write(to: clip)
    let a = try ProjectStore.importAsset(from: clip, kind: .video,
                                         media: MediaInfo(width: 1920, height: 1080, duration: 6, codec: "avc1"), into: projectURL)
    p.addAsset(a)
    let screen = p.addObject(.videoPlane, name: "Screen", asset: a.id)
    p.updateObject(screen) { $0.transform.position = Vec3(0, 1, -2) }
    try ProjectStore.save(p, to: projectURL)
    let (pkg, updated) = try PackageExporter.export(p, projectFolder: projectURL, to: dir.appendingPathComponent("Orbit.hcganim"),
                                                    created: fixedDate)
    return (updated, projectURL, pkg)
}

final class ValuesTests: XCTestCase {
    func testColourHexRoundTrip() {
        XCTAssertEqual(RGBAColor(hex: "#ff8000")?.hex, "#FF8000")
        XCTAssertEqual(RGBAColor(hex: "#11223380")?.hex, "#11223380")
        XCTAssertNil(RGBAColor(hex: "ff8000"))
        XCTAssertNil(RGBAColor(hex: "#ff80"))
        XCTAssertNil(RGBAColor(hex: "#gg8000"))
    }

    func testAnimValueJSON() throws {
        let vals: [AnimValue] = [.scalar(1.5), .bool(true), .vector(Vec3(1, 2, 3)), .color(RGBAColor(hex: "#102030")!)]
        let data = try JSONEncoder().encode(vals)
        XCTAssertEqual(try JSONDecoder().decode([AnimValue].self, from: data), vals)
        XCTAssertThrowsError(try JSONDecoder().decode([AnimValue].self, from: Data(#"["red"]"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([Vec3].self, from: Data("[[1,2]]".utf8)))
    }

    func testCommandsJSON() throws {
        let cmds: [ControlCommand] = [.play, .pause, .stop, .seek(time: 1), .setLoop(false), .setRate(2),
                                      .setParameter(id: "accent", value: .color(.white))]
        let data = try JSONEncoder().encode(cmds)
        XCTAssertEqual(try JSONDecoder().decode([ControlCommand].self, from: data), cmds)
        XCTAssertThrowsError(try JSONDecoder().decode([ControlCommand].self, from: Data(#"[{"command":"exec","path":"/bin/sh"}]"#.utf8)))
    }

    func testEventNames() {
        for ok in ["app.play", "host.launch", "timeline.ended", "package.loaded", "app.launch_button-2"] {
            XCTAssertTrue(TriggerSpec.isValidEventName(ok), ok)
        }
        for bad in ["play", "app.", "app.1x", "system.boot", "app.a.b", "app.é", "javascript.alert"] {
            XCTAssertFalse(TriggerSpec.isValidEventName(bad), bad)
        }
    }

    func testSafePaths() {
        XCTAssertTrue(PackagePath.isSafe("media/clip.mp4"))
        XCTAssertTrue(PackagePath.isSafe("scenes/scene-main.json"))
        for bad in ["../x.mp4", "/etc/passwd", "a/../b.mp4", "./a.mp4", ".hidden/a.png", "a\\b.png", "a//b.png",
                    "a/b/c/d/e.png", "", "c:x.png", "media/.x.mp4"] {
            XCTAssertFalse(PackagePath.isSafe(bad), bad)
        }
    }
}

final class EvaluatorTests: XCTestCase {
    func testTracksAndEasing() throws {
        let p = SampleProjects.orbit()
        let s1 = SceneEvaluator.evaluate(p.scene, at: 1)
        XCTAssertEqual(s1.nodes["node-cube"]!.rotation.y, 90, accuracy: 1e-9) // linear 0→360 over 4 s
        XCTAssertEqual(s1.nodes["node-pivot"]!.rotation.y, -180, accuracy: 1e-9)
        XCTAssertEqual(s1.nodes["node-cube"]!.position.y, 0.225, accuracy: 1e-9) // easeInOut midpoint of 0→0.45
        let s0 = SceneEvaluator.evaluate(p.scene, at: 0)
        let s3 = SceneEvaluator.evaluate(p.scene, at: 3)
        XCTAssertNotEqual(s0.nodes["node-cube"], s3.nodes["node-cube"])
        // Held after the end, before the start.
        XCTAssertEqual(SceneEvaluator.evaluate(p.scene, at: 99).nodes["node-cube"]!.rotation.y, 360, accuracy: 1e-9)
        XCTAssertEqual(SceneEvaluator.evaluate(p.scene, at: -1).nodes["node-cube"]!.rotation.y, 0, accuracy: 1e-9)
        // Untracked node keeps its base values.
        XCTAssertEqual(s1.nodes["node-floor"]!.position, Vec3(0, -1, 0))
    }

    func testStepAndEases() {
        XCTAssertEqual(Ease.apply(.step, 0.9), 0)
        XCTAssertEqual(Ease.apply(.easeIn, 0.5), 0.125, accuracy: 1e-12)
        XCTAssertEqual(Ease.apply(.easeOut, 0.5), 0.875, accuracy: 1e-12)
        XCTAssertEqual(Ease.apply(.easeInOut, 1), 1, accuracy: 1e-12)
    }

    func testBindings() {
        let p = SampleProjects.orbit()
        let red = RGBAColor(hex: "#FF0000")!
        let e = SceneEvaluator.evaluate(p.scene, at: 1, parameters: ["accent": .color(red), "speed": .scalar(2)])
        XCTAssertEqual(e.nodes["node-moon"]!.color, red)
        XCTAssertEqual(e.rateMultiplier, 2)
    }
}

final class ControllerTests: XCTestCase {
    func controller() -> PlaybackController {
        let p = SampleProjects.orbit()
        return PlaybackController(duration: p.scene.duration, playback: p.playback, controls: p.controls)
    }

    func testAutoplayAdvanceLoop() {
        let c = controller()
        c.start()
        XCTAssertEqual(c.state, .playing)
        c.advance(by: 1.5)
        XCTAssertEqual(c.time, 1.5, accuracy: 1e-9)
        c.advance(by: 3)
        XCTAssertEqual(c.time, 0.5, accuracy: 1e-9)
        XCTAssertTrue(c.eventLog.contains { $0.hasPrefix("timeline.looped") })
    }

    func testCommandsAndTriggers() throws {
        let c = controller()
        c.start(autoplay: false)
        XCTAssertEqual(c.state, .stopped)
        XCTAssertEqual(c.handle(event: "app.play"), 1)
        XCTAssertEqual(c.state, .playing)
        c.advance(by: 1)
        XCTAssertEqual(c.handle(event: "app.pause"), 1)
        XCTAssertEqual(c.state, .paused)
        c.advance(by: 1)
        XCTAssertEqual(c.time, 1, accuracy: 1e-9) // paused: no advance
        XCTAssertEqual(c.handle(event: "app.unknown"), 0)
        try c.apply(.setLoop(false))
        try c.apply(.play)
        c.advance(by: 10)
        XCTAssertEqual(c.state, .finished)
        XCTAssertEqual(c.time, 4)
        XCTAssertTrue(c.eventLog.contains { $0.hasPrefix("timeline.ended") })
        try c.apply(.play) // restart from 0 after finishing
        XCTAssertEqual(c.time, 0)
        try c.apply(.stop)
        XCTAssertEqual(c.state, .stopped)
    }

    func testParameterValidation() throws {
        let c = controller()
        try c.apply(.setParameter(id: "speed", value: .scalar(100)))
        XCTAssertEqual(c.parameters["speed"], .scalar(4)) // clamped to max
        XCTAssertThrowsError(try c.apply(.setParameter(id: "speed", value: .color(.white))))
        XCTAssertThrowsError(try c.apply(.setParameter(id: "nope", value: .scalar(1))))
        XCTAssertThrowsError(try c.apply(.seek(time: 99)))
        XCTAssertThrowsError(try c.apply(.setRate(0)))
    }

    func testFallbackPolicies() throws {
        let c = controller()
        c.start()
        c.advance(by: 2)
        c.conditions = SystemConditions(reduceMotion: true)
        XCTAssertEqual(c.mode, .still(reason: "Reduce Motion"))
        XCTAssertEqual(c.displayTime, 1) // the package's still time
        c.advance(by: 1)
        XCTAssertEqual(c.time, 2, accuracy: 1e-9) // no motion while still
        c.conditions = SystemConditions(lowPower: true)
        XCTAssertEqual(c.mode, .still(reason: "Low Power Mode"))
        c.conditions = SystemConditions()
        c.advance(by: 0.5)
        XCTAssertEqual(c.time, 2.5, accuracy: 1e-9)
    }

    func testRateMultiplier() {
        let c = controller()
        c.start()
        c.rateMultiplier = 2
        c.advance(by: 0.5)
        XCTAssertEqual(c.time, 1, accuracy: 1e-9)
    }
}

final class StudioRoundTripTests: XCTestCase {
    func testNewProjectEditing() throws {
        var p = StudioProject.new(name: "Test")
        let box = p.addObject(.box)
        let sphere = p.addObject(.sphere)
        XCTAssertTrue(p.setParent(sphere, to: box))
        XCTAssertFalse(p.setParent(box, to: sphere)) // cycle refused
        p.setKeyframe(node: box, property: .position, time: 0, value: .vector(.zero))
        p.setKeyframe(node: box, property: .position, time: 2, value: .vector(Vec3(1, 0, 0)))
        p.setKeyframe(node: box, property: .position, time: 1, value: .vector(Vec3(0.5, 1, 0)))
        p.setKeyframe(node: box, property: .position, time: 1.0004, value: .vector(Vec3(0.5, 2, 0))) // replaces
        XCTAssertEqual(p.scene.tracks[0].keyframes.map(\.time), [0, 1, 2])
        XCTAssertEqual(p.scene.tracks[0].keyframes[1].value, .vector(Vec3(0.5, 2, 0)))
        try p.validate()
        p.deleteObject(box)
        XCTAssertNil(p.scene.node(box))
        XCTAssertEqual(p.scene.node(sphere)?.parent, nil)
        XCTAssertTrue(p.scene.tracks.isEmpty)
        p.setKeyframe(node: sphere, property: .scale, time: 3.9, value: .vector(.one))
        p.setDuration(2)
        XCTAssertTrue(p.scene.tracks.isEmpty) // keyframes beyond the new duration go
    }

    func testSaveReopenExportStableIDs() throws {
        let dir = tempDir()
        let (updated, projectURL, pkg) = try makeExported(dir)
        // Reopen: identical content (modified stamp aside).
        var reopened = try ProjectStore.open(projectURL)
        var expected = updated
        expected.modified = reopened.modified
        expected.lastExportedVersion = nil
        reopened.lastExportedVersion = nil
        XCTAssertEqual(reopened, expected)

        // Package: ids carried over, hashes valid, dependencies declared.
        XCTAssertEqual(pkg.manifest.id, updated.id)
        XCTAssertEqual(pkg.manifest.version, "1.0.0")
        XCTAssertEqual(pkg.manifest.entry, "scene-main")
        XCTAssertEqual(pkg.manifest.generator.app, "Animation Studio ⭐")
        let scene = try XCTUnwrap(pkg.entryScene)
        XCTAssertEqual(Set(scene.nodes.map(\.id)), Set(updated.scene.nodes.map(\.id)))
        let video = try XCTUnwrap(pkg.manifest.assets.first { $0.kind == .video })
        XCTAssertEqual(video.id, updated.assets[0].id)
        XCTAssertEqual(pkg.manifest.asset("scene-main")?.dependencies, [video.id])
        XCTAssertEqual(Set(pkg.manifest.requires.features), [.scene3d, .video, .parameters, .triggers])
        XCTAssertTrue(pkg.manifest.requires.targets.contains(.macosCenter))

        // Second export: same package id, next version.
        let (pkg2, updated2) = try PackageExporter.export(updated, projectFolder: projectURL,
                                                          to: dir.appendingPathComponent("Orbit.hcganim"), created: fixedDate)
        XCTAssertEqual(pkg2.manifest.id, pkg.manifest.id)
        XCTAssertEqual(pkg2.manifest.version, "1.0.1")
        XCTAssertEqual(updated2.lastExportedVersion, "1.0.1")
        XCTAssertEqual(pkg2.manifest.asset("scene-main")?.sha256, pkg.manifest.asset("scene-main")?.sha256)
    }

    func testDeterministicExport() throws {
        let dir = tempDir()
        let p = SampleProjects.orbit()
        let proj = dir.appendingPathComponent("S.hcgstudio")
        try ProjectStore.save(p, to: proj)
        let a = try PackageExporter.export(p, projectFolder: proj, to: dir.appendingPathComponent("A.hcganim"), created: fixedDate).0
        let b = try PackageExporter.export(p, projectFolder: proj, to: dir.appendingPathComponent("B.hcganim"), created: fixedDate).0
        let ma = try Data(contentsOf: a.folder.appendingPathComponent("manifest.json"))
        let mb = try Data(contentsOf: b.folder.appendingPathComponent("manifest.json"))
        XCTAssertEqual(ma, mb)
    }

    func testEditedAssetDetectedOnOpen() throws {
        let dir = tempDir()
        let (p, projectURL, _) = try makeExported(dir)
        try ProjectStore.save(p, to: projectURL)
        let u = ProjectStore.assetURL(p.assets[0], in: projectURL)
        var d = try Data(contentsOf: u); d[d.count - 1] ^= 0xFF; try d.write(to: u)
        XCTAssertThrowsError(try ProjectStore.open(projectURL)) { XCTAssertEqual(($0 as? PackError)?.code, .checksumMismatch) }
    }

    func testPreflightReports() throws {
        let dir = tempDir()
        let (p, projectURL, _) = try makeExported(dir)
        let pre = PackageExporter.preflight(p, projectFolder: projectURL)
        XCTAssertTrue(pre.canExport)
        let byTarget = Dictionary(uniqueKeysWithValues: pre.reports.map { ($0.target, $0.status) })
        XCTAssertEqual(byTarget[.macosCenter], .supported)
        XCTAssertEqual(byTarget[.macosEmbedded], .supported)
        XCTAssertEqual(byTarget[.iosEmbedded], .limited)
        let empty = StudioProject.new()
        XCTAssertFalse(PackageExporter.preflight(empty, projectFolder: dir).canExport)
        // Video-only content is not playable by the iOS adapter.
        let r = TargetCompatibility.evaluate(ContentSummary(features: [.video], videoCodecs: ["avc1"], videoOnly: true), for: .iosEmbedded)
        XCTAssertEqual(r.status, .unsupported)
        let odd = TargetCompatibility.evaluate(ContentSummary(features: [.video], videoCodecs: ["vp09"]), for: .macosCenter)
        XCTAssertEqual(odd.status, .limited)
    }

    func testImportRefusesWrongContent() throws {
        let dir = tempDir()
        let proj = dir.appendingPathComponent("P.hcgstudio")
        try ProjectStore.save(StudioProject.new(), to: proj)
        let fake = dir.appendingPathComponent("evil.mp4")
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: fake)
        XCTAssertThrowsError(try ProjectStore.importAsset(from: fake, kind: .video,
                                                          media: MediaInfo(width: 10, height: 10, duration: 1), into: proj)) {
            XCTAssertEqual(($0 as? PackError)?.code, .unsupportedMediaType)
        }
        let script = dir.appendingPathComponent("tool.sh")
        try Data("x".utf8).write(to: script)
        XCTAssertThrowsError(try ProjectStore.importAsset(from: script, kind: .image,
                                                          media: MediaInfo(width: 10, height: 10), into: proj))
    }
}

final class PackageValidationTests: XCTestCase {
    func exported() throws -> (URL, AnimationPackage) {
        let dir = tempDir()
        let pkg = try makeExported(dir).2
        return (pkg.folder, pkg)
    }

    func rewriteManifest(_ folder: URL, _ change: (inout [String: JSONValue]) -> Void) throws {
        let u = folder.appendingPathComponent("manifest.json")
        var o = JSONValue.parse(try Data(contentsOf: u))!.objectValue!
        change(&o)
        try JSONValue.object(o).canonicalData().write(to: u)
    }

    func expectRefusal(_ folder: URL, _ code: PackError.Code, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try PackageReader.load(folder: folder), file: file, line: line) {
            XCTAssertEqual(($0 as? PackError)?.code, code, "\($0)", file: file, line: line)
        }
    }

    func testValidPackageLoads() throws {
        let (folder, _) = try exported()
        let p = try PackageReader.load(folder: folder)
        XCTAssertEqual(p.warnings, [])
        XCTAssertNotNil(p.url(of: "scene-main"))
    }

    func testTamperedMediaRefused() throws {
        let (folder, pkg) = try exported()
        let v = pkg.manifest.assets.first { $0.kind == .video }!
        let u = folder.appendingPathComponent(v.file)
        var d = try Data(contentsOf: u); d[100] ^= 0x01; try d.write(to: u)
        expectRefusal(folder, .checksumMismatch)
        XCTAssertNoThrow(try PackageReader.load(folder: folder, verifyHashes: false)) // library refresh mode
    }

    func testTamperedSceneAlwaysRefused() throws {
        let (folder, _) = try exported()
        let u = folder.appendingPathComponent("scenes/scene-main.json")
        var s = try String(contentsOf: u, encoding: .utf8)
        s = s.replacingOccurrences(of: "\"Cube\"", with: "\"Cubf\"")
        try s.write(to: u, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PackageReader.load(folder: folder, verifyHashes: false))
    }

    func testUndeclaredFileRefused() throws {
        let (folder, _) = try exported()
        try Data("#!/bin/sh".utf8).write(to: folder.appendingPathComponent("media/run.sh"))
        expectRefusal(folder, .undeclaredFile)
    }

    func testSymlinkRefused() throws {
        let (folder, _) = try exported()
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("media/link.mp4").path,
                                                   withDestinationPath: "/etc/hosts")
        expectRefusal(folder, .unsafeFileName)
    }

    func testTraversalPathRefused() throws {
        let (folder, _) = try exported()
        try rewriteManifest(folder) { o in
            var assets = o["assets"]!.arrayValue!
            var a = assets[0].objectValue!
            a["file"] = "../outside.png"
            assets[0] = .object(a)
            o["assets"] = .array(assets)
        }
        expectRefusal(folder, .unsafeFileName)
    }

    func testNewerVersionRefused() throws {
        let (folder, _) = try exported()
        try rewriteManifest(folder) { $0["formatVersion"] = 2 }
        expectRefusal(folder, .unsupportedVersion)
        try rewriteManifest(folder) { o in
            o["formatVersion"] = 1
            var r = o["requires"]!.objectValue!; r["engineVersion"] = 9; o["requires"] = .object(r)
        }
        expectRefusal(folder, .unsupportedVersion)
    }

    func testWrongFormatRefused() throws {
        let (folder, _) = try exported()
        try rewriteManifest(folder) { $0["format"] = "com.example.other" }
        expectRefusal(folder, .notAPreset)
    }

    func testDependencyRulesEnforced() throws {
        let (folder, pkg) = try exported()
        let videoID = pkg.manifest.assets.first { $0.kind == .video }!.id
        // Scene uses the video but no longer declares it.
        try rewriteManifest(folder) { o in
            o["assets"] = .array(o["assets"]!.arrayValue!.map { a in
                var x = a.objectValue!
                if x["id"]?.stringValue == "scene-main" { x["dependencies"] = [] }
                return .object(x)
            })
        }
        expectRefusal(folder, .dependency)
        // Circular dependency.
        try rewriteManifest(folder) { o in
            o["assets"] = .array(o["assets"]!.arrayValue!.map { a in
                var x = a.objectValue!
                if x["id"]?.stringValue == "scene-main" { x["dependencies"] = [.string(videoID)] }
                if x["id"]?.stringValue == videoID { x["dependencies"] = ["scene-main"] }
                return .object(x)
            })
        }
        expectRefusal(folder, .dependency)
    }

    func testUndeclaredTriggerCommandRefused() throws {
        let (folder, _) = try exported()
        try rewriteManifest(folder) { o in
            var c = o["controls"]!.objectValue!
            var t = c["triggers"]!.arrayValue!
            t.append(["id": "bad", "event": "app.go", "actions": [["command": "setParameter", "parameter": "missing", "value": 1]]])
            c["triggers"] = .array(t)
            o["controls"] = .object(c)
        }
        expectRefusal(folder, .invalidControl)
    }

    func testLimitsEnforced() throws {
        let (folder, _) = try exported()
        var limits = PackageLimits.standard
        limits.maxVideoBytes = 100
        XCTAssertThrowsError(try PackageReader.load(folder: folder, limits: limits)) {
            XCTAssertEqual(($0 as? PackError)?.code, .limitExceeded)
        }
        limits = .standard
        limits.maxNodes = 2
        XCTAssertThrowsError(try PackageReader.load(folder: folder, limits: limits))
    }

    func testFailedExportLeavesNothing() throws {
        let dir = tempDir()
        var p = SampleProjects.orbit()
        let proj = dir.appendingPathComponent("P.hcgstudio")
        try ProjectStore.save(p, to: proj)
        p.scene.tracks[0].keyframes[0].time = 99 // invalid
        XCTAssertThrowsError(try PackageExporter.export(p, projectFolder: proj, to: dir.appendingPathComponent("X.hcganim")))
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0 != "P.hcgstudio" }
        XCTAssertEqual(left, [])
    }
}
