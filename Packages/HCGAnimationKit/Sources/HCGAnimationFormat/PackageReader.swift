//
//  PackageReader.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  Opens and validates an animation package folder. Every player (Animation Center - macOS, HCGAnimationPlayer in
//  other apps, the HCG Server download path) goes through this before touching a file. Rules:
//
//  - format identifier must match; a higher formatVersion or engineVersion is refused ("update to use it");
//  - every listed path is relative, at most 4 plain components, never `..`, never hidden, never a symlink, and
//    resolves inside the folder;
//  - every file in the folder must be listed (undeclared files are refused, so nothing can ride along);
//  - every file must be of an allowed kind by extension AND by content (JSON / PNG / JPEG / ISO-BMFF);
//  - sizes and counts are bounded (PackageLimits); sizes and SHA-256 must match the manifest;
//  - dependencies must exist, have the right kind, and not form a cycle;
//  - scenes are checked node by node (ids, parents, tracks, bindings, numbers).
//
//  Nothing in a package is executed. Unknown JSON keys are ignored (additive changes within version 1).
//

import Foundation
import HCGAnimationPack

public struct PackageLimits: Equatable, Sendable {
    public var maxManifestBytes: Int64 = 1 << 20          // 1 MB
    public var maxSceneBytes: Int64 = 8 << 20             // 8 MB
    public var maxImageBytes: Int64 = 64 << 20            // 64 MB
    public var maxVideoBytes: Int64 = 2 << 30             // 2 GB
    public var maxTotalBytes: Int64 = 4 << 30             // 4 GB
    public var maxAssets = 256
    public var maxNodes = 1000
    public var maxKeyframes = 50_000
    public var maxDuration: Double = 600
    public var maxPixels: Double = 8192
    public var maxPathDepth = 4

    public init() {}
    public static let standard = PackageLimits()

    public func maxBytes(_ kind: AssetKind) -> Int64 {
        switch kind {
        case .scene: return maxSceneBytes
        case .image: return maxImageBytes
        case .video: return maxVideoBytes
        }
    }
}

public struct PackageIssue: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: String, Sendable { case error, warning }
    public var severity: Severity
    public var message: String
    public var description: String { "\(severity.rawValue): \(message)" }
}

/// A validated package: the manifest, its scenes, and where it lives.
public struct AnimationPackage: Sendable {
    public var folder: URL
    public var manifest: PackageManifest
    public var scenes: [String: SceneDocument]
    public var warnings: [String]

    public var entryScene: SceneDocument? { scenes[manifest.entry] }
    public var isVideoOnly: Bool { manifest.entryAsset?.kind == .video }

    public func url(of assetID: String) -> URL? {
        guard let a = manifest.asset(assetID) else { return nil }
        return PackagePath.resolve(a.file, in: folder)
    }

    public var posterURL: URL? { manifest.poster.flatMap(url(of:)) }
}

public enum PackagePath {
    /// Whether a manifest path is acceptable: relative, forward slashes, plain components (no `.`/`..`, nothing
    /// hidden, no `\` or `:`), at most `maxDepth` components.
    public static func isSafe(_ path: String, maxDepth: Int = 4) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 512, !path.hasPrefix("/") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= maxDepth else { return false }
        return parts.allSatisfy { BackgroundPreset.isSafeFileName($0) && $0 != "." && $0 != ".." }
    }

    public static func resolve(_ path: String, in folder: URL) -> URL? {
        guard isSafe(path) else { return nil }
        var u = folder
        for p in path.split(separator: "/") { u.appendPathComponent(String(p)) }
        return u
    }
}

public enum PackageReader {
    /// Reads and validates a package folder. Throws `PackError` with a message naming the problem.
    /// `verifyHashes: false` skips hashing large media (e.g. a library refresh); downloads and imports always verify.
    public static func load(folder: URL, limits: PackageLimits = .standard, verifyHashes: Bool = true) throws
        -> AnimationPackage {
        let fm = FileManager.default
        let root = folder.standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw PackError(.unreadable, "\(root.lastPathComponent) is not a package folder.")
        }
        guard try !isSymlink(root) else {
            throw PackError(.unsafeFileName, "\(root.lastPathComponent) is a symbolic link; packages must be real folders.")
        }
        let manifestURL = root.appendingPathComponent(PackageFormat.manifestFile)
        let manifestData = try readRegularFile(manifestURL, root: root, maxBytes: limits.maxManifestBytes,
                                               what: PackageFormat.manifestFile)
        let manifest = try decodeManifest(manifestData)
        var warnings: [String] = []

        try checkManifest(manifest, limits: limits, warnings: &warnings)

        // Files on disk vs files listed.
        let declared = Set(manifest.assets.map(\.file))
        for rel in try listFiles(root) where rel != PackageFormat.manifestFile && !declared.contains(rel) {
            if (rel as NSString).lastPathComponent == ".DS_Store" { continue }
            throw PackError(.undeclaredFile, "\(rel) is in the package but not listed in its manifest; such packages are refused.")
        }

        // Each listed file: safe path, regular file, kind by extension and content, size and hash.
        var scenes: [String: SceneDocument] = [:]
        for a in manifest.assets {
            guard let url = PackagePath.resolve(a.file, in: root) else {
                throw PackError(.unsafeFileName, "Asset \(a.id): the path \(a.file) is not allowed.")
            }
            let ext = (a.file as NSString).pathExtension.lowercased()
            guard a.kind.allowedExtensions.contains(ext) else {
                throw PackError(.unsupportedMediaType, "Asset \(a.id): .\(ext) files are not supported for \(a.kind.rawValue) assets.")
            }
            guard a.bytes >= 0, a.bytes <= limits.maxBytes(a.kind) else {
                throw PackError(.limitExceeded, "Asset \(a.id) is larger than the \(a.kind.rawValue) limit (\(limits.maxBytes(a.kind)) bytes).")
            }
            try checkRegularFile(url, root: root, what: a.file)
            let size = try fileSize(url)
            guard size == a.bytes else {
                throw PackError(.sizeMismatch, "\(a.file) has \(size) bytes; the manifest says \(a.bytes).")
            }
            try sniff(url, kind: a.kind, ext: ext, file: a.file)
            if a.kind == .scene || verifyHashes {
                let (hex, _) = try Checksum.sha256(of: url)
                guard hex == a.sha256 else {
                    throw PackError(.checksumMismatch, "\(a.file) does not match its SHA-256 in the manifest (changed or damaged).")
                }
            }
            if a.kind == .scene {
                let data = try Data(contentsOf: url)
                let scene = try CanonicalJSON.decode(SceneDocument.self, from: data, what: a.file)
                try SceneValidator.validate(scene, asset: a, manifest: manifest, limits: limits, warnings: &warnings)
                scenes[a.id] = scene
            }
        }

        return AnimationPackage(folder: root, manifest: manifest, scenes: scenes, warnings: warnings)
    }

    public static func decodeManifest(_ data: Data) throws -> PackageManifest {
        guard let obj = JSONValue.parse(data)?.objectValue else {
            throw PackError(.notAPreset, "manifest.json is not a JSON object.")
        }
        guard obj["format"]?.stringValue == PackageFormat.identifier else {
            throw PackError(.notAPreset, "This is not an HCG animation package (format must be \(PackageFormat.identifier)).")
        }
        guard let v = obj["formatVersion"]?.numberValue, v == v.rounded(), v >= 1 else {
            throw PackError(.invalidValue, "formatVersion must be a whole number.")
        }
        guard Int(v) <= PackageFormat.version else {
            throw PackError(.unsupportedVersion, "This package uses format version \(Int(v)); update to use it (this reader supports \(PackageFormat.version)).")
        }
        return try CanonicalJSON.decode(PackageManifest.self, from: data, what: "manifest.json")
    }

    static func checkManifest(_ m: PackageManifest, limits: PackageLimits, warnings: inout [String]) throws {
        guard UUID(uuidString: m.id) != nil else { throw PackError(.invalidValue, "The package id must be a UUID.") }
        guard PackageManifest.isSemanticVersion(m.version) else {
            throw PackError(.invalidValue, "The package version must look like 1.0.0, not \(m.version).")
        }
        guard m.requires.engineVersion <= PackageFormat.engineVersion else {
            throw PackError(.unsupportedVersion, "This package needs engine version \(m.requires.engineVersion); update to use it.")
        }
        guard !m.assets.isEmpty, m.assets.count <= limits.maxAssets else {
            throw PackError(.limitExceeded, "A package lists 1–\(limits.maxAssets) assets; this one lists \(m.assets.count).")
        }
        var ids = Set<String>(), files = Set<String>()
        for a in m.assets {
            guard isValidID(a.id) else { throw PackError(.invalidValue, "Asset id \(a.id) is not allowed (letters, digits, - and _).") }
            guard ids.insert(a.id).inserted else { throw PackError(.invalidValue, "Asset id \(a.id) is listed twice.") }
            guard PackagePath.isSafe(a.file, maxDepth: limits.maxPathDepth), a.file != PackageFormat.manifestFile else {
                throw PackError(.unsafeFileName, "Asset \(a.id): the path \(a.file) is not allowed.")
            }
            guard files.insert(a.file.lowercased()).inserted else {
                throw PackError(.invalidValue, "\(a.file) is listed twice.")
            }
            guard a.sha256.count == 64, a.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw PackError(.invalidValue, "Asset \(a.id): sha256 must be 64 lowercase hex digits.")
            }
            if a.kind == .video || a.kind == .image {
                guard let media = a.media, media.width >= 1, media.height >= 1,
                      media.width <= limits.maxPixels, media.height <= limits.maxPixels else {
                    throw PackError(.invalidValue, "Asset \(a.id): media width/height must be 1–\(Int(limits.maxPixels)) px.")
                }
                if a.kind == .video {
                    guard let d = media.duration, d > 0, d <= limits.maxDuration else {
                        throw PackError(.limitExceeded, "Asset \(a.id): video duration must be 0–\(Int(limits.maxDuration)) s.")
                    }
                    if let codec = media.codec, !["avc1", "hvc1", "hev1"].contains(codec) {
                        warnings.append("Asset \(a.id): codec \(codec) may not play on every target (H.264 or HEVC is recommended).")
                    }
                }
            }
        }
        let total = m.totalBytes
        guard total <= limits.maxTotalBytes else {
            throw PackError(.limitExceeded, "The package is \(total) bytes; the limit is \(limits.maxTotalBytes).")
        }
        // Dependencies: exist, no self-reference, no cycle.
        for a in m.assets {
            for d in a.dependencies {
                guard d != a.id, ids.contains(d) else {
                    throw PackError(.dependency, "Asset \(a.id) depends on \(d), which is not in the package.")
                }
            }
        }
        try checkAcyclic(m.assets)
        guard let entry = m.entryAsset, entry.kind == .scene || entry.kind == .video else {
            throw PackError(.dependency, "The entry \(m.entry) must be a scene or video asset in the package.")
        }
        if let p = m.poster {
            guard m.asset(p)?.kind == .image else { throw PackError(.dependency, "The poster \(p) must be an image asset.") }
        }
        // Playback.
        let pb = m.playback
        guard pb.duration > 0, pb.duration <= limits.maxDuration, pb.duration.isFinite else {
            throw PackError(.invalidValue, "playback.duration must be 0–\(Int(limits.maxDuration)) s.")
        }
        guard pb.rate > 0, pb.rate <= 8, (1...240).contains(pb.frameRate) else {
            throw PackError(.invalidValue, "playback.rate must be 0–8 and frameRate 1–240.")
        }
        guard pb.stillTime >= 0, pb.stillTime <= pb.duration else {
            throw PackError(.invalidValue, "playback.stillTime must lie within the duration.")
        }
        try checkControls(m.controls, duration: pb.duration)
    }

    public static func checkControls(_ c: ControlsSpec, duration: Double) throws {
        var pids = Set<String>()
        for p in c.parameters {
            guard isValidID(p.id), pids.insert(p.id).inserted else {
                throw PackError(.invalidControl, "Parameter id \(p.id) is not allowed or repeated.")
            }
            guard p.type != .vector else { throw PackError(.invalidControl, "Parameter \(p.id): vector parameters are not supported in version 1.") }
            guard p.defaultValue.kind == p.type, p.defaultValue.isFinite else {
                throw PackError(.invalidControl, "Parameter \(p.id): the default is not a \(p.type.rawValue).")
            }
            if let lo = p.min, let hi = p.max, !(lo.isFinite && hi.isFinite && lo <= hi) {
                throw PackError(.invalidControl, "Parameter \(p.id): min must not exceed max.")
            }
        }
        var tids = Set<String>()
        for t in c.triggers {
            guard isValidID(t.id), tids.insert(t.id).inserted else {
                throw PackError(.invalidControl, "Trigger id \(t.id) is not allowed or repeated.")
            }
            guard TriggerSpec.isValidEventName(t.event) else {
                throw PackError(.invalidControl, "Trigger \(t.id): event \(t.event) must be package.*, timeline.*, host.* or app.*.")
            }
            guard (1...32).contains(t.actions.count) else {
                throw PackError(.invalidControl, "Trigger \(t.id) needs 1–32 actions.")
            }
            for a in t.actions { try validate(a, controls: c, duration: duration, context: "Trigger \(t.id)") }
        }
    }

    /// Checks a command against the package's declarations (also used for commands from host apps).
    public static func validate(_ a: ControlCommand, controls c: ControlsSpec, duration: Double, context: String) throws {
        switch a {
        case .play, .pause, .stop, .setLoop: break
        case .seek(let t):
            guard t.isFinite, t >= 0, t <= duration else { throw PackError(.invalidControl, "\(context): seek time must be 0–\(duration) s.") }
        case .setRate(let r):
            guard r.isFinite, r > 0, r <= 8 else { throw PackError(.invalidControl, "\(context): rate must be 0–8.") }
        case .setParameter(let id, let v):
            guard let p = c.parameter(id) else { throw PackError(.invalidControl, "\(context): there is no parameter \(id).") }
            guard p.accept(v) != nil else { throw PackError(.invalidControl, "\(context): \(id) takes a \(p.type.rawValue).") }
        }
    }

    public static func isValidID(_ s: String) -> Bool {
        guard (1...80).contains(s.utf8.count) else { return false }
        return s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    static func checkAcyclic(_ assets: [AssetEntry]) throws {
        let deps = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0.dependencies) })
        var state: [String: Int] = [:] // 1 visiting, 2 done
        func visit(_ id: String) throws {
            if state[id] == 2 { return }
            if state[id] == 1 { throw PackError(.dependency, "Assets depend on each other in a circle (at \(id)).") }
            state[id] = 1
            for d in deps[id] ?? [] { try visit(d) }
            state[id] = 2
        }
        for a in assets { try visit(a.id) }
    }

    // MARK: Files

    static func isSymlink(_ url: URL) throws -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Lists every non-directory entry below `root` as relative paths, refusing symbolic links anywhere.
    static func listFiles(_ root: URL) throws -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        func walk(_ dir: URL, _ prefix: String, depth: Int) throws {
            guard depth <= 8 else { throw PackError(.limitExceeded, "Folders are nested too deeply.") }
            let names = try fm.contentsOfDirectory(atPath: dir.path)
            guard names.count <= 4096 else { throw PackError(.limitExceeded, "A package folder holds too many files.") }
            for name in names.sorted() {
                let u = dir.appendingPathComponent(name)
                let rel = prefix.isEmpty ? name : prefix + "/" + name
                let attrs = try fm.attributesOfItem(atPath: u.path)
                let type = attrs[.type] as? FileAttributeType
                if type == .typeSymbolicLink {
                    throw PackError(.unsafeFileName, "\(rel) is a symbolic link; packages must not contain links.")
                } else if type == .typeDirectory {
                    try walk(u, rel, depth: depth + 1)
                } else if type == .typeRegular {
                    out.append(rel)
                } else {
                    throw PackError(.unsafeFileName, "\(rel) is not a regular file.")
                }
            }
        }
        try walk(root, "", depth: 0)
        return out
    }

    static func checkRegularFile(_ url: URL, root: URL, what: String) throws {
        let fm = FileManager.default
        // No link in any component between the root and the file.
        var u = url
        while u.path.count > root.path.count {
            guard let attrs = try? fm.attributesOfItem(atPath: u.path) else {
                throw PackError(.unreadable, "\(what) is missing.")
            }
            if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                throw PackError(.unsafeFileName, "\(what) goes through a symbolic link.")
            }
            u.deleteLastPathComponent()
        }
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else {
            throw PackError(.unsafeFileName, "\(what) is not a regular file.")
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved.hasPrefix(base + "/") else {
            throw PackError(.unsafeFileName, "\(what) resolves outside the package.")
        }
    }

    static func readRegularFile(_ url: URL, root: URL, maxBytes: Int64, what: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PackError(.unreadable, "The package has no \(what).")
        }
        try checkRegularFile(url, root: root, what: what)
        guard try fileSize(url) <= maxBytes else { throw PackError(.limitExceeded, "\(what) is larger than \(maxBytes) bytes.") }
        return try Data(contentsOf: url)
    }

    public static func fileSize(_ url: URL) throws -> Int64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.size] as? NSNumber)?.int64Value ?? -1
    }

    /// Content check by leading bytes, so a renamed file of another type is refused.
    public static func sniff(_ url: URL, kind: AssetKind, ext: String, file: String) throws {
        guard let h = try? FileHandle(forReadingFrom: url) else { throw PackError(.unreadable, "\(file) could not be read.") }
        defer { try? h.close() }
        let head = [UInt8](h.readData(ofLength: 16))
        let ok: Bool
        switch kind {
        case .scene:
            let first = head.first { ![0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }
            ok = first == UInt8(ascii: "{")
        case .image:
            if ext == "png" { ok = head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) }
            else { ok = head.starts(with: [0xFF, 0xD8, 0xFF]) }
        case .video:
            // ISO base media / QuickTime: a box type in bytes 4..<8.
            let boxes: Set<String> = ["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot"]
            ok = head.count >= 8 && boxes.contains(String(decoding: head[4..<8], as: UTF8.self))
        }
        guard ok else {
            throw PackError(.unsupportedMediaType, "\(file) is not a valid \(kind.rawValue) file (its content does not match .\(ext)).")
        }
    }
}
