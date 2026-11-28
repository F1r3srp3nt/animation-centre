//
//  StudioProject.swift
//  HCGStudioCore — Hakmi Capital Group
//
//  Animation Studio's project document (`<Name>.hcgstudio/`: `project.json` + `assets/`). The project owns the
//  editable scene, the imported media and the package settings; exporting turns it into an animation package
//  (`.hcganim`) with the same stable ids. Foundation only, so saving, reopening, editing and exporting are tested on
//  Linux; the Mac app adds only UI and media probing.
//

import Foundation
import HCGAnimationFormat
import HCGAnimationPack

public enum ProjectFormat {
    public static let identifier = "com.hakmicapitalgroup.animation-studio-project"
    public static let version = 1
    public static let fileExtension = "hcgstudio"
    public static let projectFile = "project.json"
    public static let assetsFolder = "assets"
}

public struct ProjectAsset: Equatable, Sendable, Codable, Identifiable {
    /// Stable asset id, reused as the package asset id on export.
    public var id: String
    public var kind: AssetKind
    public var name: String
    /// File name inside `assets/`.
    public var file: String
    public var bytes: Int64
    public var sha256: String
    public var media: MediaInfo?
    public var imported: String
}

public struct StudioProject: Equatable, Sendable, Codable {
    public var format: String = ProjectFormat.identifier
    public var formatVersion: Int = ProjectFormat.version
    /// Also the exported package id, so every export of this project is a version of one package.
    public var id: String
    public var name: String
    public var created: String
    public var modified: String
    /// Version of the last export; the next export increments the patch number.
    public var lastExportedVersion: String?
    public var scene: SceneDocument
    public var assets: [ProjectAsset]
    public var playback: PlaybackSpec
    public var controls: ControlsSpec

    public init(id: String = UUID().uuidString, name: String, scene: SceneDocument, assets: [ProjectAsset] = [],
                playback: PlaybackSpec? = nil, controls: ControlsSpec = StudioProject.defaultControls) {
        let now = PackageWriter.isoDate(Date())
        self.id = id; self.name = name; self.created = now; self.modified = now; self.scene = scene
        self.assets = assets; self.playback = playback ?? PlaybackSpec(duration: scene.duration)
        self.controls = controls
    }

    /// Triggers every new project starts with, so host apps can drive it without editing anything.
    public static let defaultControls = ControlsSpec(parameters: [], triggers: [
        TriggerSpec(id: "app-play", event: "app.play", actions: [.seek(time: 0), .play]),
        TriggerSpec(id: "app-pause", event: "app.pause", actions: [.pause]),
        TriggerSpec(id: "app-resume", event: "app.resume", actions: [.play]),
        TriggerSpec(id: "app-stop", event: "app.stop", actions: [.stop]),
    ])

    public func asset(_ id: String) -> ProjectAsset? { assets.first { $0.id == id } }

    public var assetKinds: [String: AssetKind] { Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0.kind) }) }

    /// Validation the editor runs before saving and exporting (same scene rules as packages).
    public func validate() throws {
        guard format == ProjectFormat.identifier else { throw PackError(.notAPreset, "This is not an Animation Studio project.") }
        guard formatVersion <= ProjectFormat.version else {
            throw PackError(.unsupportedVersion, "This project was saved by a newer Animation Studio; update to open it.")
        }
        guard UUID(uuidString: id) != nil else { throw PackError(.invalidValue, "The project id must be a UUID.") }
        var ids = Set<String>()
        for a in assets {
            guard PackageReader.isValidID(a.id), ids.insert(a.id).inserted else {
                throw PackError(.invalidValue, "Asset id \(a.id) is not allowed or repeated.")
            }
            guard BackgroundPreset.isSafeFileName(a.file) else { throw PackError(.unsafeFileName, "Asset file \(a.file) is not allowed.") }
            guard a.kind != .scene else { throw PackError(.invalidValue, "Projects keep their scene in project.json.") }
        }
        try PackageReader.checkControls(controls, duration: scene.duration)
        try SceneValidator.validate(scene, assetKinds: assetKinds, parameters: controls.parameters)
    }
}

// MARK: - Save / open

public enum ProjectStore {
    public static func save(_ project: StudioProject, to folder: URL) throws {
        try project.validate()
        let fm = FileManager.default
        try fm.createDirectory(at: folder.appendingPathComponent(ProjectFormat.assetsFolder), withIntermediateDirectories: true)
        var p = project
        p.modified = PackageWriter.isoDate(Date())
        let data = try CanonicalJSON.data(p)
        // Atomic replace of project.json; assets are copied in on import and never rewritten.
        let target = folder.appendingPathComponent(ProjectFormat.projectFile)
        let tmp = folder.appendingPathComponent(".project.json.tmp")
        try data.write(to: tmp)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: tmp, to: target)
        // Remove asset files the project no longer references.
        let assetsDir = folder.appendingPathComponent(ProjectFormat.assetsFolder)
        let keep = Set(p.assets.map(\.file))
        for name in (try? fm.contentsOfDirectory(atPath: assetsDir.path)) ?? [] where !keep.contains(name) && !name.hasPrefix(".") {
            try? fm.removeItem(at: assetsDir.appendingPathComponent(name))
        }
    }

    /// Opens a project and checks every asset's size and SHA-256.
    public static func open(_ folder: URL) throws -> StudioProject {
        let url = folder.appendingPathComponent(ProjectFormat.projectFile)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PackError(.unreadable, "\(folder.lastPathComponent) has no project.json.")
        }
        let data = try Data(contentsOf: url)
        guard let obj = JSONValue.parse(data)?.objectValue, obj["format"]?.stringValue == ProjectFormat.identifier else {
            throw PackError(.notAPreset, "This is not an Animation Studio project.")
        }
        if let v = obj["formatVersion"]?.numberValue, Int(v) > ProjectFormat.version {
            throw PackError(.unsupportedVersion, "This project was saved by a newer Animation Studio; update to open it.")
        }
        let p = try CanonicalJSON.decode(StudioProject.self, from: data, what: "project.json")
        try p.validate()
        for a in p.assets {
            let u = assetURL(a, in: folder)
            guard FileManager.default.fileExists(atPath: u.path) else {
                throw PackError(.unreadable, "The project's \(a.name) (\(a.file)) is missing.")
            }
            let (hex, bytes) = try Checksum.sha256(of: u)
            guard hex == a.sha256, bytes == a.bytes else {
                throw PackError(.checksumMismatch, "The project's \(a.name) has changed on disk since it was imported.")
            }
        }
        return p
    }

    public static func assetURL(_ a: ProjectAsset, in folder: URL) -> URL {
        folder.appendingPathComponent(ProjectFormat.assetsFolder).appendingPathComponent(a.file)
    }

    /// Copies a video or image into the project and returns its asset record (not yet added to the project).
    /// `media` comes from the caller (AVFoundation on the Mac, ffprobe/arguments in the CLI).
    public static func importAsset(from source: URL, kind: AssetKind, media: MediaInfo, into folder: URL) throws -> ProjectAsset {
        guard kind != .scene else { throw PackError(.invalidValue, "Scenes are not imported as files.") }
        let ext = source.pathExtension.lowercased()
        guard kind.allowedExtensions.contains(ext) else {
            throw PackError(.unsupportedMediaType, ".\(ext) is not a supported \(kind.rawValue) type (\(kind.allowedExtensions.sorted().joined(separator: ", "))).")
        }
        let limits = PackageLimits.standard
        let size = try PackageReader.fileSize(source)
        guard size <= limits.maxBytes(kind) else { throw PackError(.limitExceeded, "\(source.lastPathComponent) is larger than the \(kind.rawValue) limit.") }
        guard media.width >= 1, media.height >= 1, media.width <= limits.maxPixels, media.height <= limits.maxPixels else {
            throw PackError(.limitExceeded, "\(source.lastPathComponent) must be 1–\(Int(limits.maxPixels)) px per side.")
        }
        if kind == .video {
            guard let d = media.duration, d > 0, d <= limits.maxDuration else {
                throw PackError(.limitExceeded, "\(source.lastPathComponent) must be 0–\(Int(limits.maxDuration)) s long.")
            }
        }
        try PackageReader.sniff(source, kind: kind, ext: ext, file: source.lastPathComponent)
        let id = StudioIDs.make(kind.rawValue)
        let file = "\(id).\(ext == "jpeg" ? "jpg" : ext)"
        let dir = folder.appendingPathComponent(ProjectFormat.assetsFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(file)
        try FileManager.default.copyItem(at: source, to: dest)
        let (hex, bytes) = try Checksum.sha256(of: dest)
        return ProjectAsset(id: id, kind: kind, name: String(source.deletingPathExtension().lastPathComponent.prefix(120)),
                            file: file, bytes: bytes, sha256: hex, media: media, imported: PackageWriter.isoDate(Date()))
    }
}

public enum StudioIDs {
    /// `prefix-xxxxxxxx`: short, stable once assigned, unique within a project.
    public static func make(_ prefix: String) -> String {
        prefix + "-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(10)
    }
}
