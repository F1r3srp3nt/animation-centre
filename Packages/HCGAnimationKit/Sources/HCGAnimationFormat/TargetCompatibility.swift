//
//  TargetCompatibility.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  What each playback target can do with a package, shown in Animation Studio's export sheet before anything is
//  written, and in Animation Center's inspector. The facts per target are kept here, in one place, and say what is
//  verified and what is not.
//

import Foundation

public enum CompatibilityStatus: String, Sendable, Codable, Comparable {
    case supported, limited, unsupported

    public static func < (a: Self, b: Self) -> Bool {
        let order: [Self] = [.supported, .limited, .unsupported]
        return order.firstIndex(of: a)! < order.firstIndex(of: b)!
    }

    public var symbol: String {
        switch self {
        case .supported: return "✅"
        case .limited: return "🟡"
        case .unsupported: return "⛔"
        }
    }
}

public struct TargetReport: Equatable, Sendable, Codable, Identifiable {
    public var target: TargetID
    public var status: CompatibilityStatus
    public var notes: [String]
    public var id: String { target.rawValue }
}

/// What the content of a package (or a project about to be exported) uses.
public struct ContentSummary: Equatable, Sendable {
    public var features: Set<EngineFeature>
    public var videoCodecs: Set<String>
    public var maxVideoPixels: Double
    public var totalBytes: Int64
    public var nodeCount: Int
    public var videoOnly: Bool

    public init(features: Set<EngineFeature>, videoCodecs: Set<String> = [], maxVideoPixels: Double = 0,
                totalBytes: Int64 = 0, nodeCount: Int = 0, videoOnly: Bool = false) {
        self.features = features; self.videoCodecs = videoCodecs; self.maxVideoPixels = maxVideoPixels
        self.totalBytes = totalBytes; self.nodeCount = nodeCount; self.videoOnly = videoOnly
    }

    public init(package p: AnimationPackage) {
        let videos = p.manifest.assets.filter { $0.kind == .video }
        self.init(features: Set(p.manifest.requires.features),
                  videoCodecs: Set(videos.compactMap { $0.media?.codec }),
                  maxVideoPixels: videos.compactMap { $0.media.map { max($0.width, $0.height) } }.max() ?? 0,
                  totalBytes: p.manifest.totalBytes,
                  nodeCount: p.scenes.values.reduce(0) { $0 + $1.nodes.count },
                  videoOnly: p.isVideoOnly)
    }
}

public enum TargetCompatibility {
    public static let playableCodecs: Set<String> = ["avc1", "hvc1", "hev1"]

    public static func evaluate(_ c: ContentSummary) -> [TargetReport] {
        TargetID.allCases.map { evaluate(c, for: $0) }
    }

    public static func evaluate(_ c: ContentSummary, for target: TargetID) -> TargetReport {
        var status = CompatibilityStatus.supported
        var notes: [String] = []
        func worsen(_ s: CompatibilityStatus, _ note: String) { status = max(status, s); notes.append(note) }

        let unknownCodecs = c.videoCodecs.subtracting(playableCodecs)
        if !unknownCodecs.isEmpty {
            worsen(.limited, "Video codec \(unknownCodecs.sorted().joined(separator: ", ")) is not H.264/HEVC; playback depends on the device's decoders.")
        }
        if c.nodeCount > 300 {
            worsen(.limited, "\(c.nodeCount) objects: expect higher GPU and battery use, especially on the desktop.")
        }

        switch target {
        case .macosCenter:
            notes.insert("Library, preview and animated desktop on every display (\(target.minimumOS)+).", at: 0)
            if c.maxVideoPixels > 4096 {
                worsen(.limited, "Video wider than 4K: decoding may fall back to software on older Macs.")
            }
        case .macosEmbedded:
            notes.insert("HCGAnimationPlayer view with play/pause/stop/seek, triggers and parameters (\(target.minimumOS)+).", at: 0)
            if c.totalBytes > 500 << 20 {
                worsen(.limited, "Over 500 MB: large for bundling inside an app.")
            }
        case .iosEmbedded:
            if c.videoOnly {
                worsen(.unsupported, "Video-only packages are not played by the iOS adapter yet; use pack v1 / HCGBackgroundKit for iOS video backgrounds.")
            } else {
                worsen(.limited, "The iOS adapter is compiled in CI but has not been run on an iPhone or iPad yet.")
                if c.features.contains(.video) {
                    worsen(.limited, "Video planes on iOS are untested.")
                }
                if c.maxVideoPixels > 3840 {
                    worsen(.limited, "Video larger than 4K is heavy for phones.")
                }
            }
            if c.totalBytes > 200 << 20 {
                worsen(.limited, "Over 200 MB: large for an iOS app bundle or download.")
            }
        }
        return TargetReport(target: target, status: status, notes: notes)
    }
}
