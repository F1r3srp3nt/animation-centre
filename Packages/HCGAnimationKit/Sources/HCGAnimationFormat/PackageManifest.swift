//
//  PackageManifest.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  The manifest of an HCG animation package (`com.hakmicapitalgroup.animation-package`, format version 1): a folder
//  `<Name>.hcganim/` with `manifest.json` and the files it lists. Stable asset ids, per-file sizes and SHA-256,
//  dependencies between assets, target requirements, playback metadata and declarative controls/triggers.
//  Spec: docs/ANIMATION-PACKAGE.md. Pack v1 (`.hcgpack`, video placements) stays a separate, still-supported format.
//

import Foundation
import HCGAnimationPack

public enum PackageFormat {
    public static let identifier = "com.hakmicapitalgroup.animation-package"
    public static let version = 1
    public static let fileExtension = "hcganim"
    public static let manifestFile = "manifest.json"
    /// The engine feature level this reader implements. Packages requiring more are refused.
    public static let engineVersion = 1
}

public enum AssetKind: String, CaseIterable, Sendable, Codable {
    case scene, video, image

    /// File extensions accepted per kind (lowercase). Content is also sniffed; see PackageReader.
    public var allowedExtensions: Set<String> {
        switch self {
        case .scene: return ["json"]
        case .video: return ["mp4", "m4v", "mov"]
        case .image: return ["png", "jpg", "jpeg"]
        }
    }
}

public struct MediaInfo: Equatable, Sendable, Codable {
    public var width: Double
    public var height: Double
    /// Seconds, for video.
    public var duration: Double?
    /// FourCC, for video: `avc1` (H.264) or `hvc1`/`hev1` (HEVC) are playable everywhere this engine runs.
    public var codec: String?

    public init(width: Double, height: Double, duration: Double? = nil, codec: String? = nil) {
        self.width = width; self.height = height; self.duration = duration; self.codec = codec
    }
}

public struct AssetEntry: Equatable, Sendable, Codable, Identifiable {
    /// Stable id (`scene-…`, `video-…`, `image-…`), kept across exports of the same project.
    public var id: String
    public var kind: AssetKind
    /// Relative path inside the package, forward slashes, e.g. `media/clip.mp4`.
    public var file: String
    public var bytes: Int64
    /// Lowercase hex SHA-256 of the file.
    public var sha256: String
    /// Asset ids this asset needs (a scene lists the videos and images it shows).
    public var dependencies: [String]
    public var media: MediaInfo?

    public init(id: String, kind: AssetKind, file: String, bytes: Int64, sha256: String, dependencies: [String] = [],
                media: MediaInfo? = nil) {
        self.id = id; self.kind = kind; self.file = file; self.bytes = bytes; self.sha256 = sha256
        self.dependencies = dependencies; self.media = media
    }

    enum CodingKeys: String, CodingKey { case id, kind, file, bytes, sha256, dependencies, media }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(AssetKind.self, forKey: .kind)
        file = try c.decode(String.self, forKey: .file)
        bytes = try c.decode(Int64.self, forKey: .bytes)
        sha256 = try c.decode(String.self, forKey: .sha256)
        dependencies = try c.decodeIfPresent([String].self, forKey: .dependencies) ?? []
        media = try c.decodeIfPresent(MediaInfo.self, forKey: .media)
    }
}

public struct Generator: Equatable, Sendable, Codable {
    public var app: String
    public var version: String
    public init(app: String, version: String) { self.app = app; self.version = version }
}

/// How a player shows the package when nothing else is said.
public struct PlaybackSpec: Equatable, Sendable, Codable {
    /// Seconds (the entry scene's duration, or the video's).
    public var duration: Double
    public var loop: Bool
    /// Start playing as soon as it is loaded (desktop and previews). Embedded hosts may override.
    public var autoplay: Bool
    public var rate: Double
    public var frameRate: Int
    /// What to show while Reduce Motion is on: the still frame (`still`) or keep playing (`play`).
    public var reduceMotion: MotionPolicy
    /// What to show in Low Power Mode: `still`, `play` or `system` (draw nothing).
    public var lowPower: PowerPolicy
    /// Time of the still frame in seconds.
    public var stillTime: Double
    /// Video entries only: how the video fills its view.
    public var scaling: Scaling

    public init(duration: Double, loop: Bool = true, autoplay: Bool = true, rate: Double = 1, frameRate: Int = 60,
                reduceMotion: MotionPolicy = .still, lowPower: PowerPolicy = .still, stillTime: Double = 0,
                scaling: Scaling = .fill) {
        self.duration = duration; self.loop = loop; self.autoplay = autoplay; self.rate = rate
        self.frameRate = frameRate; self.reduceMotion = reduceMotion; self.lowPower = lowPower
        self.stillTime = stillTime; self.scaling = scaling
    }

    enum CodingKeys: String, CodingKey {
        case duration, loop, autoplay, rate, frameRate, reduceMotion, lowPower, stillTime, scaling
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = try c.decode(Double.self, forKey: .duration)
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
        autoplay = try c.decodeIfPresent(Bool.self, forKey: .autoplay) ?? true
        rate = try c.decodeIfPresent(Double.self, forKey: .rate) ?? 1
        frameRate = try c.decodeIfPresent(Int.self, forKey: .frameRate) ?? 60
        reduceMotion = try c.decodeIfPresent(MotionPolicy.self, forKey: .reduceMotion) ?? .still
        lowPower = try c.decodeIfPresent(PowerPolicy.self, forKey: .lowPower) ?? .still
        stillTime = try c.decodeIfPresent(Double.self, forKey: .stillTime) ?? 0
        scaling = try c.decodeIfPresent(Scaling.self, forKey: .scaling) ?? .fill
    }
}

public struct ParameterSpec: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var type: AnimValue.Kind
    public var defaultValue: AnimValue
    public var min: Double?
    public var max: Double?

    public init(id: String, name: String, type: AnimValue.Kind, defaultValue: AnimValue, min: Double? = nil,
                max: Double? = nil) {
        self.id = id; self.name = name; self.type = type; self.defaultValue = defaultValue; self.min = min
        self.max = max
    }

    enum CodingKeys: String, CodingKey { case id, name, type, defaultValue = "default", min, max }

    /// The value clamped to the declared range; nil when the type does not match.
    public func accept(_ v: AnimValue) -> AnimValue? {
        guard v.kind == type, v.isFinite else { return nil }
        if case .scalar(let d) = v {
            var x = d
            if let lo = min { x = Swift.max(x, lo) }
            if let hi = max { x = Swift.min(x, hi) }
            return .scalar(x)
        }
        return v
    }
}

/// A declarative player command. JSON: `{"command": "seek", "time": 1.5}`. There is no command that runs code.
public enum ControlCommand: Equatable, Sendable, Codable {
    case play
    case pause
    case stop
    case seek(time: Double)
    case setLoop(Bool)
    case setRate(Double)
    case setParameter(id: String, value: AnimValue)

    public static let names = ["play", "pause", "stop", "seek", "setLoop", "setRate", "setParameter"]

    public var name: String {
        switch self {
        case .play: return "play"
        case .pause: return "pause"
        case .stop: return "stop"
        case .seek: return "seek"
        case .setLoop: return "setLoop"
        case .setRate: return "setRate"
        case .setParameter: return "setParameter"
        }
    }

    enum CodingKeys: String, CodingKey { case command, time, loop, rate, parameter, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .command)
        switch name {
        case "play": self = .play
        case "pause": self = .pause
        case "stop": self = .stop
        case "seek": self = .seek(time: try c.decode(Double.self, forKey: .time))
        case "setLoop": self = .setLoop(try c.decode(Bool.self, forKey: .loop))
        case "setRate": self = .setRate(try c.decode(Double.self, forKey: .rate))
        case "setParameter":
            self = .setParameter(id: try c.decode(String.self, forKey: .parameter),
                                 value: try c.decode(AnimValue.self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(forKey: .command, in: c,
                                                   debugDescription: "unknown command \(name)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .command)
        switch self {
        case .play, .pause, .stop: break
        case .seek(let t): try c.encode(t, forKey: .time)
        case .setLoop(let l): try c.encode(l, forKey: .loop)
        case .setRate(let r): try c.encode(r, forKey: .rate)
        case .setParameter(let id, let v): try c.encode(id, forKey: .parameter); try c.encode(v, forKey: .value)
        }
    }
}

/// When `event` happens, run `actions` in order. Events: `package.loaded`, `timeline.ended`, `timeline.looped`
/// (from the engine) and `host.<name>` / `app.<name>` (sent by the host application).
public struct TriggerSpec: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var event: String
    public var actions: [ControlCommand]

    public init(id: String, event: String, actions: [ControlCommand]) {
        self.id = id; self.event = event; self.actions = actions
    }

    public static func isValidEventName(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard s.utf8.count <= 64, parts.count == 2, ["package", "timeline", "host", "app"].contains(String(parts[0]))
        else { return false }
        let tail = parts[1]
        guard let first = tail.unicodeScalars.first, CharacterSet.letters.contains(first) else { return false }
        return tail.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
            && tail.unicodeScalars.allSatisfy { $0.isASCII }
    }
}

public struct ControlsSpec: Equatable, Sendable, Codable {
    public var parameters: [ParameterSpec]
    public var triggers: [TriggerSpec]

    public init(parameters: [ParameterSpec] = [], triggers: [TriggerSpec] = []) {
        self.parameters = parameters; self.triggers = triggers
    }

    enum CodingKeys: String, CodingKey { case parameters, triggers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        parameters = try c.decodeIfPresent([ParameterSpec].self, forKey: .parameters) ?? []
        triggers = try c.decodeIfPresent([TriggerSpec].self, forKey: .triggers) ?? []
    }

    public func parameter(_ id: String) -> ParameterSpec? { parameters.first { $0.id == id } }

    /// Host events the package reacts to (for documentation in hosts and in Center's inspector).
    public var hostEvents: [String] {
        Array(Set(triggers.map(\.event).filter { $0.hasPrefix("app.") || $0.hasPrefix("host.") })).sorted()
    }
}

/// What a package needs from a player.
public enum EngineFeature: String, CaseIterable, Sendable, Codable {
    case scene3d, video, image, parameters, triggers
}

public enum TargetID: String, CaseIterable, Sendable, Codable {
    /// Animation Center - macOS: library, preview, desktop.
    case macosCenter = "macos.center"
    /// HCGAnimationPlayer embedded in a macOS HCG application.
    case macosEmbedded = "macos.embedded"
    /// HCGAnimationPlayer embedded in an iOS / iPadOS HCG application.
    case iosEmbedded = "ios.embedded"

    public var title: String {
        switch self {
        case .macosCenter: return "Animation Center - macOS"
        case .macosEmbedded: return "Mac apps (HCGAnimationPlayer)"
        case .iosEmbedded: return "iOS / iPadOS apps (HCGAnimationPlayer)"
        }
    }

    public var minimumOS: String {
        switch self {
        case .macosCenter, .macosEmbedded: return "macOS 14.0"
        case .iosEmbedded: return "iOS 15.0"
        }
    }
}

public struct Requirements: Equatable, Sendable, Codable {
    public var engineVersion: Int
    public var features: [EngineFeature]
    /// Targets the exporter checked and declares compatible (informational; readers decide for themselves).
    public var targets: [TargetID]

    public init(engineVersion: Int = PackageFormat.engineVersion, features: [EngineFeature], targets: [TargetID]) {
        self.engineVersion = engineVersion; self.features = features; self.targets = targets
    }
}

public struct PackageManifest: Equatable, Sendable, Codable {
    public var format: String = PackageFormat.identifier
    public var formatVersion: Int = PackageFormat.version
    /// Stable package id (UUID), the same for every version exported from one project.
    public var id: String
    /// Content version, semantic `major.minor.patch`; increases with each export.
    public var version: String
    public var name: String
    /// ISO 8601.
    public var created: String
    public var generator: Generator
    /// Asset id of the entry: a scene, or a video for video-only packages.
    public var entry: String
    /// Asset id of an image to show before the first frame and in lists.
    public var poster: String?
    public var assets: [AssetEntry]
    public var playback: PlaybackSpec
    public var controls: ControlsSpec
    public var requires: Requirements

    public init(id: String, version: String, name: String, created: String, generator: Generator, entry: String,
                poster: String?, assets: [AssetEntry], playback: PlaybackSpec, controls: ControlsSpec,
                requires: Requirements) {
        self.id = id; self.version = version; self.name = name; self.created = created; self.generator = generator
        self.entry = entry; self.poster = poster; self.assets = assets; self.playback = playback
        self.controls = controls; self.requires = requires
    }

    enum CodingKeys: String, CodingKey {
        case format, formatVersion, id, version, name, created, generator, entry, poster, assets, playback, controls,
             requires
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        id = try c.decode(String.self, forKey: .id)
        version = try c.decode(String.self, forKey: .version)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Animation"
        created = try c.decodeIfPresent(String.self, forKey: .created) ?? ""
        generator = try c.decodeIfPresent(Generator.self, forKey: .generator) ?? Generator(app: "unknown", version: "")
        entry = try c.decode(String.self, forKey: .entry)
        poster = try c.decodeIfPresent(String.self, forKey: .poster)
        assets = try c.decode([AssetEntry].self, forKey: .assets)
        playback = try c.decode(PlaybackSpec.self, forKey: .playback)
        controls = try c.decodeIfPresent(ControlsSpec.self, forKey: .controls) ?? ControlsSpec()
        requires = try c.decodeIfPresent(Requirements.self, forKey: .requires)
            ?? Requirements(features: [], targets: [])
    }

    public func asset(_ id: String) -> AssetEntry? { assets.first { $0.id == id } }
    public var entryAsset: AssetEntry? { asset(entry) }
    public var totalBytes: Int64 { assets.reduce(0) { $0 + $1.bytes } }

    public static func isSemanticVersion(_ s: String) -> Bool {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 3 && p.allSatisfy { !$0.isEmpty && $0.count <= 6 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }
}

// MARK: - Canonical JSON

public enum CanonicalJSON {
    /// Sorted keys, two-space indentation, whole numbers without a fraction (HCGAnimationPack's writer), so the same
    /// document gives the same bytes on macOS, iOS and Linux.
    public static func data<T: Encodable>(_ value: T) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let raw = try enc.encode(value)
        guard let v = JSONValue.parse(raw) else {
            throw PackError(.invalidValue, "Could not write the document as JSON.")
        }
        return v.canonicalData()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data, what: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let DecodingError.dataCorrupted(ctx) {
            throw PackError(.invalidValue, "\(what): \(ctx.debugDescription)\(path(ctx.codingPath))")
        } catch let DecodingError.keyNotFound(key, ctx) {
            throw PackError(.missingValue, "\(what): missing \"\(key.stringValue)\"\(path(ctx.codingPath))")
        } catch let DecodingError.typeMismatch(_, ctx) {
            throw PackError(.invalidValue, "\(what): wrong type\(path(ctx.codingPath + []))")
        } catch let DecodingError.valueNotFound(_, ctx) {
            throw PackError(.missingValue, "\(what): missing value\(path(ctx.codingPath))")
        } catch {
            throw PackError(.notAPreset, "\(what) is not valid JSON.")
        }
    }

    private static func path(_ p: [CodingKey]) -> String {
        p.isEmpty ? "" : " at " + p.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }
}
