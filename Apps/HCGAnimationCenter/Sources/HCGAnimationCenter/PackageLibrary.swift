//
//  PackageLibrary.swift
//  Animation Center - macOS — Hakmi Capital Group
//
//  Animation packages (`.hcganim`, format v1: 3D scenes, video, declarative controls) in the same library folder as
//  the video packs (`.hcgpack`). Every package is validated (paths, sizes, formats, every SHA-256) before it is copied
//  in; a plain video file becomes a video-only package, so videos and scenes share one player and one desktop path.
//

import AppKit
import AVFoundation
import Foundation
import HCGAnimationFormat
import HCGAnimationPack

struct PackageItem: Identifiable, Equatable {
    var package: AnimationPackage
    var id: String { package.manifest.id + "@" + package.manifest.version }
    var name: String { package.manifest.name }
    var folder: URL { package.folder }

    static func == (a: PackageItem, b: PackageItem) -> Bool { a.id == b.id && a.folder == b.folder }
}

@MainActor
final class PackageLibrary: ObservableObject {
    @Published private(set) var items: [PackageItem] = []
    @Published var selectedID: String?
    let folder: URL

    init(folder: URL) { self.folder = folder }

    var selected: PackageItem? { items.first { $0.id == selectedID } }

    func reload() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [PackageItem] = []
        for u in urls where u.pathExtension == PackageFormat.fileExtension && !u.lastPathComponent.hasPrefix(".") {
            do {
                // Media hashes were verified on import; a refresh re-checks structure, sizes and the scenes' hashes.
                out.append(PackageItem(package: try PackageReader.load(folder: u, verifyHashes: false)))
            } catch {
                EventLog.shared.log("packages: skipped \(u.lastPathComponent): \(error.localizedDescription)")
            }
        }
        items = out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if selected == nil { selectedID = items.first?.id }
    }

    /// Bundled sample (HCG Orbit), once per library folder.
    func seedSampleIfNeeded(_ sample: URL?) {
        let marker = folder.appendingPathComponent(".sample-package-added")
        guard let sample, !FileManager.default.fileExists(atPath: marker.path) else { return }
        _ = try? importPackage(sample, select: false)
        try? Data("1\n".utf8).write(to: marker)
    }

    /// Validates a package and copies it into the library (replacing the same id and version).
    @discardableResult
    func importPackage(_ source: URL, select: Bool = true) throws -> PackageItem {
        let p = try PackageReader.load(folder: source, verifyHashes: true)
        let name = "\(p.manifest.id)-\(p.manifest.version).\(PackageFormat.fileExtension)"
        let dest = folder.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        if source.standardizedFileURL != dest.standardizedFileURL {
            let staging = folder.appendingPathComponent(".import-\(UUID().uuidString.prefix(8))")
            try fm.copyItem(at: source, to: staging)
            do {
                _ = try PackageReader.load(folder: staging, verifyHashes: true) // the copy, not the source
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: staging, to: dest)
        }
        EventLog.shared.log("packages: imported \(p.manifest.name) \(p.manifest.version) [\(p.manifest.id)]")
        reload()
        let item = items.first { $0.folder.standardizedFileURL == dest.standardizedFileURL } ?? PackageItem(package: p)
        if select { selectedID = item.id }
        return item
    }

    /// Wraps a video file (MP4 / MOV / M4V) in a video-only package with a poster frame.
    @discardableResult
    func importVideo(_ url: URL, select: Bool = true) async throws -> PackageItem {
        let ext = url.pathExtension.lowercased()
        guard AssetKind.video.allowedExtensions.contains(ext) else {
            throw PackError(.unsupportedMediaType, ".\(ext) is not supported. Use MP4, MOV or M4V (H.264 or HEVC). GIFs can be imported as video packs from the editor.")
        }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw PackError(.mediaUnplayable, "\(url.lastPathComponent) has no video track.")
        }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let size = CGRect(origin: .zero, size: natural).applying(transform).size
        var codec: String?
        if let f = try await track.load(.formatDescriptions).first {
            let c = CMFormatDescriptionGetMediaSubType(f)
            codec = String(bytes: [24, 16, 8, 0].map { UInt8((c >> $0) & 0xFF) }, encoding: .ascii)
        }
        let poster = await PosterFrame.png(of: url, at: min(1, duration / 2))
        let media = HCGAnimationFormat.MediaInfo(width: abs(size.width).rounded(), height: abs(size.height).rounded(),
                              duration: (duration * 1000).rounded() / 1000, codec: codec)
        var files = [PackageBuild.FileItem(assetID: "video-main", kind: .video, source: url, file: "media/video.\(ext)", media: media)]
        var posterID: String?
        if let png = poster.data {
            posterID = "image-poster"
            files.append(PackageBuild.FileItem(assetID: "image-poster", kind: .image, data: png, file: "poster.png",
                                               media: HCGAnimationFormat.MediaInfo(width: poster.width, height: poster.height)))
        }
        let name = url.deletingPathExtension().lastPathComponent
        let build = PackageBuild(id: UUID().uuidString, version: "1.0.0", name: name,
                                 generator: Generator(app: "Animation Center - macOS", version: AppInfo.version),
                                 entry: "video-main", poster: posterID, scenes: [], files: files,
                                 playback: PlaybackSpec(duration: media.duration ?? 1, loop: true, autoplay: true,
                                                        reduceMotion: .still, lowPower: .still, stillTime: min(1, duration / 2),
                                                        scaling: .fill),
                                 controls: ControlsSpec(triggers: [
                                     TriggerSpec(id: "app-play", event: "app.play", actions: [.seek(time: 0), .play]),
                                     TriggerSpec(id: "app-pause", event: "app.pause", actions: [.pause]),
                                     TriggerSpec(id: "app-resume", event: "app.resume", actions: [.play]),
                                 ]),
                                 targets: [.macosCenter, .macosEmbedded])
        let staging = folder.appendingPathComponent(".video-\(UUID().uuidString.prefix(8)).\(PackageFormat.fileExtension)")
        let written = try PackageWriter.write(build, to: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        return try importPackage(written.folder, select: select)
    }

    func delete(_ item: PackageItem) {
        try? FileManager.default.removeItem(at: item.folder)
        EventLog.shared.log("packages: deleted \(item.name) \(item.package.manifest.version)")
        reload()
    }
}

enum PosterFrame {
    /// A PNG of one video frame (max 1280 px wide), with its size.
    static func png(of url: URL, at seconds: Double) async -> (data: Data?, width: Double, height: Double) {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1280, height: 1280)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        guard let cg = try? await gen.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image else { return (nil, 0, 0) }
        let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        return (data, Double(cg.width), Double(cg.height))
    }
}
