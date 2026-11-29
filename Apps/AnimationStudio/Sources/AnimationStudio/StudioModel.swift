//
//  StudioModel.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  The open project, the selection, the playhead and the file commands. Every edit goes through HCGStudioCore's
//  tested functions; this type only adds undo-free UI state, autosave of drafts and dialogs.
//

import AppKit
import AVFoundation
import Combine
import Foundation
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGAnimationPlayer
import HCGStudioCore
import UniformTypeIdentifiers

struct Banner: Equatable {
    var text: String
    var isError: Bool
}

/// The playhead changes up to 60 times a second: its own object, so only the timeline and viewport redraw.
@MainActor
final class Transport: ObservableObject {
    @Published var time: Double = 0
    @Published var isPlaying = false
    @Published var loop = true
    private var timer: Timer?
    private var last: Date?
    var duration: () -> Double = { 4 }

    func play() {
        guard !isPlaying else { return }
        if time >= duration() { time = 0 }
        isPlaying = true
        last = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func pause() {
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func toggle() { isPlaying ? pause() : play() }

    func stop() { pause(); time = 0 }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(last ?? now), 0.25)
        last = now
        let d = duration()
        var t = time + dt
        if t >= d {
            if loop { t = t.truncatingRemainder(dividingBy: d) } else { t = d; pause() }
        }
        time = t
    }
}

enum StudioPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if let override = ProcessInfo.processInfo.environment["ANIMATION_STUDIO_HOME"] {
            return URL(fileURLWithPath: override)
        }
        return base.appendingPathComponent("Animation Studio", isDirectory: true)
    }
    static var drafts: URL { support.appendingPathComponent("Drafts", isDirectory: true) }
    static var downloads: URL { support.appendingPathComponent("HCG Server Downloads", isDirectory: true) }
    static var exports: URL {
        if let override = ProcessInfo.processInfo.environment["ANIMATION_STUDIO_HOME"] {
            return URL(fileURLWithPath: override).appendingPathComponent("Exports", isDirectory: true)
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Animation Studio Exports", isDirectory: true)
    }
}

@MainActor
final class StudioModel: ObservableObject {
    @Published var project: StudioProject { didSet { projectChanged(from: oldValue) } }
    /// Where the project lives. Drafts live in Application Support until "Save As".
    @Published private(set) var folder: URL
    @Published private(set) var isDraft: Bool
    @Published private(set) var dirty = false
    @Published var selection: String?
    @Published var banner: Banner?
    @Published var recent: [URL] = []
    @Published var lastExport: AnimationPackage?
    @Published var showExport = false
    @Published var showServer = false
    /// Increases when the scene's structure changes (objects, geometry, materials, assets): the viewport rebuilds.
    @Published private(set) var structureVersion = 0

    let transport = Transport()
    private var autosave: Task<Void, Never>?

    init() {
        let p = StudioProject.new()
        project = p
        let f = StudioPaths.drafts.appendingPathComponent("\(p.id).hcgstudio", isDirectory: true)
        folder = f
        isDraft = true
        transport.duration = { [weak self] in self?.project.scene.duration ?? 4 }
        recent = (UserDefaults.standard.stringArray(forKey: "recentProjects") ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        try? ProjectStore.save(p, to: f)
    }

    var title: String { "\(project.name)\(dirty ? " — Edited" : "")\(isDraft ? " (draft)" : "")" }
    var selectedNode: SceneNode? { selection.flatMap { project.scene.node($0) } }

    // MARK: Change tracking

    private func projectChanged(from old: StudioProject) {
        dirty = true
        if structureSignature(old) != structureSignature(project) { structureVersion += 1 }
        if let s = selection, project.scene.node(s) == nil { selection = nil }
        if transport.time > project.scene.duration { transport.time = project.scene.duration }
        scheduleAutosave()
    }

    /// What the viewport cannot update by re-evaluating: geometry, hierarchy, static material, assets, lights, camera.
    private func structureSignature(_ p: StudioProject) -> String {
        var s = "\(p.scene.background)|\(p.scene.camera)|\(p.scene.lights)|\(p.assets.map(\.id))"
        for n in p.scene.nodes {
            s += "|\(n.id):\(n.parent ?? "-"):\(String(describing: n.geometry)):\(n.material.metalness):\(n.material.roughness):\(String(describing: n.material.emission))"
        }
        return s
    }

    private func scheduleAutosave() {
        autosave?.cancel()
        autosave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.isDraft { self.writeQuietly() }
        }
    }

    private func writeQuietly() {
        do { try ProjectStore.save(project, to: folder) } catch { /* drafts retry on the next edit */ }
    }

    func edit(_ change: (inout StudioProject) -> Void) {
        var p = project
        change(&p)
        do {
            try p.validate()
            project = p
        } catch {
            show(error)
        }
    }

    func show(_ error: Error) {
        banner = Banner(text: (error as? LocalizedError)?.errorDescription ?? "\(error)", isError: true)
    }

    func say(_ text: String) { banner = Banner(text: text, isError: false) }

    // MARK: Projects

    func newProject() {
        guard confirmDiscard() else { return }
        let p = StudioProject.new()
        let f = StudioPaths.drafts.appendingPathComponent("\(p.id).hcgstudio", isDirectory: true)
        try? ProjectStore.save(p, to: f)
        load(p, folder: f, draft: true)
    }

    func newSampleProject() {
        guard confirmDiscard() else { return }
        var p = SampleProjects.orbit(id: UUID().uuidString)
        p.name = "HCG Orbit"
        let f = StudioPaths.drafts.appendingPathComponent("\(p.id).hcgstudio", isDirectory: true)
        try? ProjectStore.save(p, to: f)
        load(p, folder: f, draft: true)
    }

    func load(_ p: StudioProject, folder f: URL, draft: Bool) {
        transport.stop()
        project = p
        folder = f
        isDraft = draft
        selection = p.scene.nodes.first(where: { $0.geometry != nil })?.id
        dirty = false
        structureVersion += 1
    }

    func open(_ url: URL) {
        do {
            let p = try ProjectStore.open(url)
            load(p, folder: url, draft: false)
            remember(url)
            say("Opened \(p.name)")
        } catch { show(error) }
    }

    func openWithPanel() {
        guard confirmDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ProjectFormat.fileExtension, conformingTo: .package) ?? .package]
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Choose an Animation Studio project (.hcgstudio)"
        if panel.runModal() == .OK, let u = panel.url { open(u) }
    }

    @discardableResult
    func save() -> Bool {
        if isDraft { return saveAs() }
        do {
            try ProjectStore.save(project, to: folder)
            dirty = false
            say("Saved \(folder.lastPathComponent)")
            return true
        } catch { show(error); return false }
    }

    @discardableResult
    func saveAs(to destination: URL? = nil) -> Bool {
        var dest = destination
        if dest == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(project.name).\(ProjectFormat.fileExtension)"
            panel.allowedContentTypes = [UTType(filenameExtension: ProjectFormat.fileExtension, conformingTo: .package) ?? .package]
            guard panel.runModal() == .OK, let u = panel.url else { return false }
            dest = u
        }
        guard var url = dest else { return false }
        if url.pathExtension != ProjectFormat.fileExtension { url.appendPathExtension(ProjectFormat.fileExtension) }
        do {
            let fm = FileManager.default
            if url.standardizedFileURL != folder.standardizedFileURL {
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: folder, to: url)
            }
            try ProjectStore.save(project, to: url)
            if isDraft { try? fm.removeItem(at: folder) }
            folder = url
            isDraft = false
            dirty = false
            remember(url)
            say("Saved \(url.lastPathComponent)")
            return true
        } catch { show(error); return false }
    }

    private func remember(_ url: URL) {
        var r = recent.filter { $0.standardizedFileURL != url.standardizedFileURL }
        r.insert(url, at: 0)
        recent = Array(r.prefix(8))
        UserDefaults.standard.set(recent.map(\.path), forKey: "recentProjects")
    }

    private func confirmDiscard() -> Bool {
        guard dirty, !isDraft, !AppFlags.isSelfTest else { return true }
        let a = NSAlert()
        a.messageText = "Save changes to \(project.name)?"
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Don't Save")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    // MARK: Objects and keyframes

    func addObject(_ kind: GeometryKind) {
        var id = ""
        edit { id = $0.addObject(kind) }
        selection = id
    }

    func deleteSelection() {
        guard let s = selection else { return }
        edit { $0.deleteObject(s) }
        selection = nil
    }

    /// Values of the selected object at the playhead (what the viewport shows).
    func evaluated(_ id: String) -> NodeState? {
        SceneEvaluator.evaluate(project.scene, at: transport.time, parameters: defaultParameters).nodes[id]
    }

    var defaultParameters: [String: AnimValue] {
        Dictionary(uniqueKeysWithValues: project.controls.parameters.map { ($0.id, $0.defaultValue) })
    }

    func isAnimated(_ id: String, _ p: AnimatableProperty) -> Bool {
        project.scene.tracks.contains { $0.node == id && $0.property == p }
    }

    /// Inspector edit: animated properties get a keyframe at the playhead (auto-key); others change the base value.
    func setValue(_ id: String, _ p: AnimatableProperty, _ v: AnimValue) {
        if isAnimated(id, p) {
            edit { $0.setKeyframe(node: id, property: p, time: transport.time, value: v) }
            return
        }
        edit { proj in
            proj.updateObject(id) { n in
                switch (p, v) {
                case (.position, .vector(let x)): n.transform.position = x
                case (.rotation, .vector(let x)): n.transform.rotation = x
                case (.scale, .vector(let x)): n.transform.scale = x
                case (.opacity, .scalar(let x)): n.opacity = min(max(x, 0), 1)
                case (.color, .color(let x)): n.material.color = x
                case (.visible, .bool(let x)): n.visible = x
                default: break
                }
            }
        }
    }

    /// "◆" button: records the current value at the playhead.
    func keyCurrent(_ id: String, _ p: AnimatableProperty) {
        guard let s = evaluated(id) else { return }
        let values = NodeValues(position: s.position, rotation: s.rotation, scale: s.scale, opacity: s.opacity,
                                color: s.color, visible: s.visible)
        edit { $0.keyCurrentValue(node: id, property: p, time: transport.time, current: values) }
    }

    func removeKey(_ id: String, _ p: AnimatableProperty) {
        edit { $0.removeKeyframe(node: id, property: p, time: transport.time) }
    }

    // MARK: Assets

    func importMedia() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .png, .jpeg]
        panel.allowsMultipleSelection = true
        panel.message = "Import videos (MP4, MOV) or images (PNG, JPEG) into the project"
        guard panel.runModal() == .OK else { return }
        for u in panel.urls { _ = importMedia(u, addToScene: false) }
    }

    /// Copies a file into the project. Returns the new asset id.
    @discardableResult
    func importMedia(_ url: URL, addToScene: Bool) -> String? {
        do {
            let (kind, media) = try MediaProbe.probe(url)
            let a = try ProjectStore.importAsset(from: url, kind: kind, media: media, into: folder)
            edit { $0.addAsset(a) }
            if addToScene { addPlane(for: a.id) }
            say("Imported \(a.name) (\(kind.rawValue), \(Int(media.width))×\(Int(media.height)))")
            return a.id
        } catch { show(error); return nil }
    }

    func addPlane(for assetID: String) {
        guard let a = project.asset(assetID) else { return }
        var id = ""
        edit {
            id = $0.addObject(a.kind == .video ? .videoPlane : .imagePlane, name: a.name, asset: a.id)
            $0.updateObject(id) { $0.transform.position = Vec3(0, 0.6, -1.5) }
        }
        selection = id
    }

    func useAsBackground(_ assetID: String?) {
        edit { $0.scene.background.asset = assetID }
    }

    func removeAsset(_ id: String) { edit { $0.removeAsset(id) } }

    func assetURL(_ id: String) -> URL? {
        project.asset(id).map { ProjectStore.assetURL($0, in: folder) }
    }

    // MARK: Export

    func preflight() -> ExportPreflight { PackageExporter.preflight(project, projectFolder: folder) }

    func defaultExportURL() -> URL {
        StudioPaths.exports.appendingPathComponent("\(project.name).\(PackageFormat.fileExtension)", isDirectory: true)
    }

    /// Exports with a rendered poster. Returns the package.
    @discardableResult
    func export(to destination: URL) -> AnimationPackage? {
        let poster = renderPosterPNG()
        do {
            let (pkg, updated) = try PackageExporter.export(project, projectFolder: folder, to: destination, posterPNG: poster)
            project = updated
            if !isDraft { try? ProjectStore.save(project, to: folder); dirty = false } else { writeQuietly() }
            lastExport = pkg
            say("Exported \(pkg.manifest.name) \(pkg.manifest.version) — \(destination.lastPathComponent)")
            return pkg
        } catch { show(error); return nil }
    }

    func renderPosterPNG(size: CGSize = CGSize(width: 1280, height: 720)) -> Data? {
        let folder = self.folder
        let p = project
        guard let cg = HCGAnimationPlayerView.renderImage(of: p.scene, assetURL: { id in
            p.asset(id).map { ProjectStore.assetURL($0, in: folder) }
        }, at: p.playback.stillTime, size: size, parameters: defaultParameters) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    func openInAnimationCenter(_ pkg: AnimationPackage) {
        let id = "com.hakmicapitalgroup.animationcenter.mac"
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            say("Animation Center - macOS is not installed. The package is at \(pkg.folder.path).")
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([pkg.folder], withApplicationAt: app, configuration: cfg) { _, error in
            if let error { DispatchQueue.main.async { MainActor.assumeIsolated { self.show(error) } } }
        }
    }
}

enum AppFlags {
    static var isSelfTest: Bool { CommandLine.arguments.contains("--self-test") }
}

/// Reads what the package format needs from a media file with AVFoundation / ImageIO.
enum MediaProbe {
    static func probe(_ url: URL) throws -> (AssetKind, MediaInfo) {
        let ext = url.pathExtension.lowercased()
        if AssetKind.image.allowedExtensions.contains(ext) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? NSNumber, let h = props[kCGImagePropertyPixelHeight] as? NSNumber
            else { throw PackError(.mediaUnplayable, "\(url.lastPathComponent) is not a readable image.") }
            return (.image, MediaInfo(width: w.doubleValue, height: h.doubleValue))
        }
        guard AssetKind.video.allowedExtensions.contains(ext) else {
            throw PackError(.unsupportedMediaType, ".\(ext) files are not supported. Use MP4/MOV video or PNG/JPEG images.")
        }
        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var result: Result<(AssetKind, MediaInfo), Error> = .failure(PackError(.mediaUnplayable, "unreadable"))
        }
        let box = Box()
        Task.detached {
            do {
                let duration = try await asset.load(.duration).seconds
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw PackError(.mediaUnplayable, "\(url.lastPathComponent) has no video track.")
                }
                let size = try await track.load(.naturalSize)
                let t = try await track.load(.preferredTransform)
                let r = CGRect(origin: .zero, size: size).applying(t)
                let formats = try await track.load(.formatDescriptions)
                var codec: String?
                if let f = formats.first {
                    let c = CMFormatDescriptionGetMediaSubType(f)
                    codec = String(bytes: [UInt8((c >> 24) & 0xFF), UInt8((c >> 16) & 0xFF), UInt8((c >> 8) & 0xFF), UInt8(c & 0xFF)],
                                   encoding: .ascii)
                }
                box.result = .success((.video, MediaInfo(width: abs(r.width).rounded(), height: abs(r.height).rounded(),
                                                     duration: (duration * 1000).rounded() / 1000, codec: codec)))
            } catch { box.result = .failure(error) }
            sem.signal()
        }
        sem.wait()
        return try box.result.get()
    }
}
