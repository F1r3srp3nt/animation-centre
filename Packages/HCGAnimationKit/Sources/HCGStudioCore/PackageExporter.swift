//
//  PackageExporter.swift
//  HCGStudioCore — Hakmi Capital Group
//
//  Project → animation package. Ids are carried over unchanged (project id = package id, asset ids, object ids), the
//  version increases with every export, and the compatibility report is computed from the same content before
//  anything is written.
//

import Foundation
import HCGAnimationFormat

public enum StudioInfo {
    public static let productName = "Animation Studio ⭐"
    public static let version = "0.2.0"
    public static var generator: Generator { Generator(app: productName, version: version) }
}

public struct ExportPreflight: Equatable, Sendable {
    public var version: String
    public var features: [EngineFeature]
    public var reports: [TargetReport]
    /// Problems that block the export (validation errors).
    public var errors: [String]
    public var estimatedBytes: Int64

    public var canExport: Bool { errors.isEmpty }
}

public enum PackageExporter {
    public static func nextVersion(after v: String?) -> String {
        guard let v, PackageManifest.isSemanticVersion(v) else { return "1.0.0" }
        let p = v.split(separator: ".").compactMap { Int($0) }
        return "\(p[0]).\(p[1]).\(p[2] + 1)"
    }

    /// Width and height from a PNG's IHDR chunk; nil if the data is not a PNG.
    public static func pngSize(_ d: Data) -> (width: Double, height: Double)? {
        let b = [UInt8](d.prefix(24))
        guard b.count == 24, b.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        func be(_ i: Int) -> Double { Double(UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])) }
        let w = be(16), h = be(20)
        return w > 0 && h > 0 ? (w, h) : nil
    }

    static func packagePath(for a: ProjectAsset) -> String {
        (a.kind == .video ? "media/" : "images/") + a.file
    }

    /// Builds the package description from a project (no files are touched).
    public static func build(_ p: StudioProject, projectFolder: URL, posterPNG: Data? = nil, created: Date = Date()) -> PackageBuild {
        let used = p.scene.referencedAssets
        var files: [PackageBuild.FileItem] = p.assets.filter { used.contains($0.id) }.map {
            PackageBuild.FileItem(assetID: $0.id, kind: $0.kind, source: ProjectStore.assetURL($0, in: projectFolder),
                                  file: packagePath(for: $0), media: $0.media)
        }
        var poster: String?
        if let png = posterPNG, let size = pngSize(png) {
            poster = "image-poster"
            files.append(PackageBuild.FileItem(assetID: "image-poster", kind: .image, data: png, file: "poster.png",
                                               media: MediaInfo(width: size.width, height: size.height)))
        }
        var playback = p.playback
        playback.duration = p.scene.duration
        playback.frameRate = p.scene.frameRate
        let sceneItem = PackageBuild.SceneItem(assetID: p.scene.id, file: "scenes/\(p.scene.id).json", scene: p.scene)
        return PackageBuild(id: p.id, version: nextVersion(after: p.lastExportedVersion), name: p.name, created: created,
                            generator: StudioInfo.generator, entry: p.scene.id, poster: poster, scenes: [sceneItem],
                            files: files, playback: playback, controls: p.controls,
                            targets: [])
    }

    public static func preflight(_ p: StudioProject, projectFolder: URL) -> ExportPreflight {
        let b = build(p, projectFolder: projectFolder)
        var errors: [String] = []
        do { try p.validate() } catch { errors.append(error.localizedDescription) }
        let videos = b.files.filter { $0.kind == .video }
        let bytes = b.files.reduce(Int64(0)) { sum, f in
            sum + (p.asset(f.assetID)?.bytes ?? Int64(f.data?.count ?? 0))
        }
        let summary = ContentSummary(features: Set(b.features),
                                     videoCodecs: Set(videos.compactMap { $0.media?.codec }),
                                     maxVideoPixels: videos.compactMap { $0.media.map { max($0.width, $0.height) } }.max() ?? 0,
                                     totalBytes: bytes, nodeCount: p.scene.nodes.count, videoOnly: false)
        if p.scene.nodes.isEmpty { errors.append("The scene is empty: add at least one object.") }
        return ExportPreflight(version: b.version, features: b.features, reports: TargetCompatibility.evaluate(summary),
                               errors: errors, estimatedBytes: bytes)
    }

    /// Exports and returns the validated package and the project with `lastExportedVersion` updated
    /// (the caller saves it). Targets marked supported or limited are declared in `requires.targets`.
    public static func export(_ p: StudioProject, projectFolder: URL, to destination: URL, posterPNG: Data? = nil,
                              created: Date = Date()) throws -> (AnimationPackage, StudioProject) {
        let pre = preflight(p, projectFolder: projectFolder)
        guard pre.canExport else {
            throw ExportError(message: pre.errors.joined(separator: "\n"))
        }
        var b = build(p, projectFolder: projectFolder, posterPNG: posterPNG, created: created)
        b.targets = pre.reports.filter { $0.status != .unsupported }.map(\.target)
        let package = try PackageWriter.write(b, to: destination)
        var updated = p
        updated.lastExportedVersion = b.version
        return (package, updated)
    }
}

public struct ExportError: Error, LocalizedError, CustomStringConvertible {
    public let message: String
    public var errorDescription: String? { message }
    public var description: String { message }
}

// MARK: - Sample

public enum SampleProjects {
    /// "HCG Orbit": a rotating chamfered cube, an orbiting sphere, a pulsing torus and a floor — the scene used by
    /// the sample package, the embed demo and the self-tests. Fixed ids so the sample is reproducible.
    public static func orbit(id: String = "8D4F5C2A-6B1E-4A97-9D33-1F0E2C7B5A10") -> StudioProject {
        var p = StudioProject(id: id, name: "HCG Orbit", scene: SceneDocument(id: "scene-main", name: "Orbit", duration: 4))
        p.created = "2026-11-28T00:00:00Z"; p.modified = p.created
        let gold = RGBAColor(hex: "#E8B23A")!, teal = RGBAColor(hex: "#2EC4B6")!, coral = RGBAColor(hex: "#FF6B6B")!
        p.scene.nodes = [
            SceneNode(id: "node-floor", name: "Floor", geometry: Geometry(kind: .plane, width: 6, height: 6),
                      material: Material(color: RGBAColor(hex: "#1B2230")!, metalness: 0, roughness: 0.9),
                      transform: Transform(position: Vec3(0, -1, 0), rotation: Vec3(-90, 0, 0))),
            SceneNode(id: "node-cube", name: "Cube", geometry: Geometry(kind: .box, width: 1.1, height: 1.1, depth: 1.1, chamfer: 0.08),
                      material: Material(color: gold, metalness: 0.6, roughness: 0.3)),
            SceneNode(id: "node-pivot", name: "Orbit Pivot", geometry: nil),
            SceneNode(id: "node-moon", name: "Moon", parent: "node-pivot", geometry: Geometry(kind: .sphere, radius: 0.3),
                      material: Material(color: teal, metalness: 0.1, roughness: 0.4),
                      transform: Transform(position: Vec3(1.9, 0.2, 0))),
            SceneNode(id: "node-ring", name: "Ring", geometry: Geometry(kind: .torus, radius: 1.5, pipeRadius: 0.05),
                      material: Material(color: coral, metalness: 0.3, roughness: 0.5, emission: RGBAColor(hex: "#401010")),
                      transform: Transform(rotation: Vec3(75, 0, 0))),
        ]
        p.scene.tracks = [
            Track(id: "track-cube-rot", node: "node-cube", property: .rotation, keyframes: [
                Keyframe(time: 0, value: .vector(Vec3(0, 0, 0)), easing: .linear),
                Keyframe(time: 4, value: .vector(Vec3(0, 360, 0)), easing: .linear)]),
            Track(id: "track-cube-pos", node: "node-cube", property: .position, keyframes: [
                Keyframe(time: 0, value: .vector(Vec3(0, 0, 0))),
                Keyframe(time: 2, value: .vector(Vec3(0, 0.45, 0))),
                Keyframe(time: 4, value: .vector(Vec3(0, 0, 0)))]),
            Track(id: "track-pivot-rot", node: "node-pivot", property: .rotation, keyframes: [
                Keyframe(time: 0, value: .vector(Vec3(0, 0, 0)), easing: .linear),
                Keyframe(time: 4, value: .vector(Vec3(0, -720, 0)), easing: .linear)]),
            Track(id: "track-ring-scale", node: "node-ring", property: .scale, keyframes: [
                Keyframe(time: 0, value: .vector(Vec3(1, 1, 1))),
                Keyframe(time: 2, value: .vector(Vec3(1.15, 1.15, 1.15))),
                Keyframe(time: 4, value: .vector(Vec3(1, 1, 1)))]),
            Track(id: "track-cube-color", node: "node-cube", property: .color, keyframes: [
                Keyframe(time: 0, value: .color(gold)),
                Keyframe(time: 2, value: .color(RGBAColor(hex: "#F5D06F")!)),
                Keyframe(time: 4, value: .color(gold))]),
        ]
        p.scene.camera = CameraSpec(position: Vec3(0, 1.8, 5.5), target: Vec3(0, 0, 0), fieldOfView: 45)
        p.playback = PlaybackSpec(duration: 4, loop: true, autoplay: true, reduceMotion: .still, lowPower: .still, stillTime: 1)
        p.exposeSpeedParameter()
        p.exposeColorParameter(node: "node-moon", id: "accent", name: "Accent colour")
        // The cube's colour track and the moon's accent binding are independent: hosts recolour the moon.
        return p
    }
}
