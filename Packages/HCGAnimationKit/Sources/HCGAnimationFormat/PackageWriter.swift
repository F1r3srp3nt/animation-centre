//
//  PackageWriter.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  Writes a package folder: scenes as canonical JSON, media copied in, sizes and SHA-256 computed, manifest last.
//  The folder is built next to the destination, validated with PackageReader, and only then moved into place, so a
//  failed export never leaves a half-written package behind.
//

import Foundation
import HCGAnimationPack

public struct PackageBuild: Sendable {
    public struct SceneItem: Sendable {
        public var assetID: String
        public var file: String
        public var scene: SceneDocument
        public init(assetID: String, file: String, scene: SceneDocument) {
            self.assetID = assetID; self.file = file; self.scene = scene
        }
    }

    public struct FileItem: Sendable {
        public var assetID: String
        public var kind: AssetKind
        public var source: URL?
        /// Bytes to write instead of copying `source` (e.g. a rendered poster).
        public var data: Data?
        public var file: String
        public var media: MediaInfo?
        public init(assetID: String, kind: AssetKind, source: URL? = nil, data: Data? = nil, file: String, media: MediaInfo?) {
            self.assetID = assetID; self.kind = kind; self.source = source; self.data = data; self.file = file
            self.media = media
        }
    }

    public var id: String
    public var version: String
    public var name: String
    public var created: Date
    public var generator: Generator
    public var entry: String
    public var poster: String?
    public var scenes: [SceneItem]
    public var files: [FileItem]
    public var playback: PlaybackSpec
    public var controls: ControlsSpec
    public var targets: [TargetID]

    public init(id: String, version: String, name: String, created: Date = Date(), generator: Generator, entry: String,
                poster: String?, scenes: [SceneItem], files: [FileItem], playback: PlaybackSpec,
                controls: ControlsSpec, targets: [TargetID]) {
        self.id = id; self.version = version; self.name = name; self.created = created; self.generator = generator
        self.entry = entry; self.poster = poster; self.scenes = scenes; self.files = files; self.playback = playback
        self.controls = controls; self.targets = targets
    }

    /// Features the content uses, derived (never typed in by hand).
    public var features: [EngineFeature] {
        var f = Set<EngineFeature>()
        if !scenes.isEmpty { f.insert(.scene3d) }
        if files.contains(where: { $0.kind == .video }) { f.insert(.video) }
        if files.contains(where: { $0.kind == .image && $0.assetID != poster }) { f.insert(.image) }
        if !controls.parameters.isEmpty { f.insert(.parameters) }
        if !controls.triggers.isEmpty { f.insert(.triggers) }
        return EngineFeature.allCases.filter(f.contains)
    }
}

public enum PackageWriter {
    public static func isoDate(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    /// Writes the package to `destination` (a `.hcganim` folder; replaced if it exists) and returns it validated.
    @discardableResult
    public static func write(_ b: PackageBuild, to destination: URL, limits: PackageLimits = .standard) throws -> AnimationPackage {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".\(destination.lastPathComponent).partial-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: staging) } }

        var assets: [AssetEntry] = []
        func place(_ rel: String) throws -> URL {
            guard let u = PackagePath.resolve(rel, in: staging) else {
                throw PackError(.unsafeFileName, "The export path \(rel) is not allowed.")
            }
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            return u
        }
        for f in b.files {
            let u = try place(f.file)
            if let data = f.data {
                try data.write(to: u)
            } else if let src = f.source {
                try fm.copyItem(at: src, to: u)
            } else {
                throw PackError(.missingValue, "Asset \(f.assetID) has no content.")
            }
            let (hex, bytes) = try Checksum.sha256(of: u)
            assets.append(AssetEntry(id: f.assetID, kind: f.kind, file: f.file, bytes: bytes, sha256: hex, media: f.media))
        }
        for s in b.scenes {
            let u = try place(s.file)
            try CanonicalJSON.data(s.scene).write(to: u)
            let (hex, bytes) = try Checksum.sha256(of: u)
            assets.append(AssetEntry(id: s.assetID, kind: .scene, file: s.file, bytes: bytes, sha256: hex,
                                     dependencies: s.scene.referencedAssets.sorted()))
        }
        assets.sort { $0.id < $1.id }
        let duration = b.scenes.first(where: { $0.assetID == b.entry })?.scene.duration ?? b.playback.duration
        var playback = b.playback
        playback.duration = duration
        playback.stillTime = min(max(playback.stillTime, 0), duration)
        let manifest = PackageManifest(id: b.id, version: b.version, name: String(b.name.prefix(120)),
                                       created: isoDate(b.created), generator: b.generator, entry: b.entry,
                                       poster: b.poster, assets: assets, playback: playback, controls: b.controls,
                                       requires: Requirements(features: b.features, targets: b.targets))
        try CanonicalJSON.data(manifest).write(to: staging.appendingPathComponent(PackageFormat.manifestFile))

        // Validate exactly what was written before it becomes visible.
        _ = try PackageReader.load(folder: staging, limits: limits)

        if fm.fileExists(atPath: destination.path) {
            let old = parent.appendingPathComponent(".\(destination.lastPathComponent).old-\(UUID().uuidString.prefix(8))")
            try fm.moveItem(at: destination, to: old)
            do { try fm.moveItem(at: staging, to: destination) } catch {
                try? fm.moveItem(at: old, to: destination)
                throw error
            }
            try? fm.removeItem(at: old)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
        committed = true
        return try PackageReader.load(folder: destination, limits: limits)
    }
}
