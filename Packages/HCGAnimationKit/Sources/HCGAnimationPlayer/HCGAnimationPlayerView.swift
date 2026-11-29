//
//  HCGAnimationPlayerView.swift
//  HCGAnimationPlayer — Hakmi Capital Group
//
//  The shared player for HCG applications. Embed it, load a `.hcganim` package, and drive it with the package's
//  declarative controls:
//
//      let player = HCGAnimationPlayerView(frame: rect)
//      player.autoplay = false
//      try player.load(packageAt: url)            // validates paths, sizes, formats and every SHA-256 first
//      player.trigger("app.play")                 // runs the package's own trigger (e.g. seek 0 + play)
//      try player.send(.pause)                    // play, pause, stop, seek, setLoop, setRate, setParameter
//      try player.setParameter("accent", .color(RGBAColor(hex: "#FF6B6B")!))
//
//  Nothing in a package is executed: the only inputs are the format's commands and values. Rendering pauses by
//  itself when the view leaves its window or the host suspends it, and follows Reduce Motion / Low Power / heat by
//  the package's policies. Scenes render with SceneKit (macOS and iOS); video-only packages use HCGPackPlayer's
//  AVFoundation renderer with the shared C layout rules (macOS).
//

#if canImport(SceneKit)
import AVFoundation
import Foundation
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import Metal
import SceneKit
#if canImport(AppKit)
import AppKit
import HCGPackPlayer
#else
import UIKit
#endif

public enum PlayerLoadError: Error, LocalizedError {
    case unsupported(String)
    public var errorDescription: String? {
        switch self { case .unsupported(let m): return m }
    }
}

@MainActor
public final class HCGAnimationPlayerView: PlatformView {
    // MARK: Public state

    public private(set) var package: AnimationPackage?
    /// Overrides the package's `playback.autoplay` (embedded hosts usually start on their own trigger).
    public var autoplay: Bool?
    /// Frame rate cap for scene rendering (resource limit). Desktop players use 30.
    public var preferredFramesPerSecond = 60 { didSet { scnView?.preferredFramesPerSecond = preferredFramesPerSecond } }
    /// When true (default) the player follows Reduce Motion / Low Power / thermal state itself.
    public var followsSystemConditions = true { didSet { updateConditions() } }
    /// Conditions supplied by the host when `followsSystemConditions` is false (Animation Center passes its monitor's).
    public var hostConditions = SystemConditions() { didSet { updateConditions() } }
    /// The host can suspend rendering (window hidden, screen locked) without changing the playback state.
    public var isSuspended = false { didSet { if oldValue != isSuspended { sync() } } }
    /// Video-only packages: how the video fills the view (defaults to the package's `playback.scaling`).
    public var videoScaling: Scaling? {
        didSet {
            #if canImport(AppKit)
            if let p = package, p.isVideoOnly { loadVideo(p) }
            #endif
        }
    }

    public var onStatusChange: ((PlayerStatus) -> Void)?
    /// Problems loading or playing, as user-readable text.
    public private(set) var lastError: String?

    public var status: PlayerStatus {
        if let d = sceneDriver { return d.withController { $0.status } }
        if let c = videoController { return c.status }
        return PlayerStatus(state: .stopped, time: 0, duration: 0, loop: false, rate: 1, mode: .none(reason: "Nothing loaded"))
    }

    /// The test hook for CI machines with Reduce Motion switched on.
    public var ignoreReduceMotion: Bool {
        get { observer.ignoreReduceMotion }
        set { observer.ignoreReduceMotion = newValue }
    }

    // MARK: Private

    private var scnView: SCNView?
    private var scene: SceneKitScene?
    private var sceneDriver: SceneDriver?
    private var videoController: PlaybackController?
    private var videoClock: Timer?
    private var lastVideoTick: Date?
    #if canImport(AppKit)
    private var videoView: PackPlayerView?
    #endif
    private let observer = SystemConditionsObserver()
    private var lastStatus: PlayerStatus?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        #if canImport(AppKit)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        #else
        backgroundColor = .black
        #endif
        observer.onChange = { [weak self] _ in self?.updateConditions() }
    }

    // MARK: Loading

    /// Loads and validates a package folder (every SHA-256 is checked unless `verify` is false).
    public func load(packageAt url: URL, verify: Bool = true) throws {
        let p = try PackageReader.load(folder: url, verifyHashes: verify)
        try load(p)
    }

    public func load(_ p: AnimationPackage) throws {
        unload()
        package = p
        lastError = nil
        if let scene = p.entryScene {
            loadScene(scene, package: p)
        } else if p.isVideoOnly {
            #if canImport(AppKit)
            loadVideo(p)
            #else
            package = nil
            throw PlayerLoadError.unsupported("Video-only packages are not supported by the iOS adapter yet.")
            #endif
        } else {
            package = nil
            throw PlayerLoadError.unsupported("The package's entry is neither a scene nor a video.")
        }
        updateConditions()
        // package.loaded triggers, then autoplay (host override first).
        if let d = sceneDriver {
            d.withController { $0.start(autoplay: autoplay) }
            d.applyNow()
        } else if let c = videoController {
            c.start(autoplay: autoplay)
        }
        sync()
    }

    public func unload() {
        scnView?.isPlaying = false
        scnView?.delegate = nil
        scnView?.scene = nil
        scnView?.removeFromSuperview()
        scnView = nil
        scene?.tearDown()
        scene = nil
        sceneDriver = nil
        videoClock?.invalidate()
        videoClock = nil
        videoController = nil
        #if canImport(AppKit)
        videoView?.unload()
        videoView?.removeFromSuperview()
        videoView = nil
        #endif
        package = nil
        lastStatus = nil
    }

    private func loadScene(_ doc: SceneDocument, package p: AnimationPackage) {
        let built = SceneKitScene(document: doc, assetURL: { p.url(of: $0) })
        if !built.missingAssets.isEmpty { lastError = "Missing assets: \(built.missingAssets.joined(separator: ", "))" }
        let controller = PlaybackController(package: p)
        let driver = SceneDriver(document: doc, built: built, controller: controller)
        driver.onEngineChange = { [weak self] in MainActor.assumeIsolated { self?.sync() } }
        let v = SCNView(frame: bounds, options: nil)
        v.scene = built.scene
        v.pointOfView = built.cameraNode
        v.delegate = driver
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = preferredFramesPerSecond
        v.backgroundColor = doc.background.color.platformColor
        v.allowsCameraControl = false
        #if canImport(AppKit)
        v.autoresizingMask = [.width, .height]
        #else
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.isUserInteractionEnabled = false
        #endif
        addSubview(v)
        scnView = v
        scene = built
        sceneDriver = driver
    }

    #if canImport(AppKit)
    private func loadVideo(_ p: AnimationPackage) {
        guard let entry = p.manifest.entryAsset, let url = p.url(of: entry.id), let media = entry.media,
              var preset = try? BackgroundPreset(mediaFile: url.lastPathComponent, width: media.width, height: media.height,
                                                 duration: media.duration ?? p.manifest.playback.duration) else {
            lastError = "The video entry could not be prepared."
            return
        }
        preset.name = p.manifest.name
        preset.loops = p.manifest.playback.loop
        preset.speed = p.manifest.playback.rate
        preset.scaling = videoScaling ?? p.manifest.playback.scaling
        preset.stillTime = p.manifest.playback.stillTime
        preset.mediaSHA256 = entry.sha256
        let v = videoView ?? PackPlayerView(frame: bounds)
        v.autoresizingMask = [.width, .height]
        v.onStateChange = { [weak self] state in
            if case .failed(let r) = state { self?.lastError = "Playback unavailable: \(r)" }
        }
        if videoView == nil { addSubview(v); videoView = v }
        v.load(preset: preset, folder: url.deletingLastPathComponent())
        if videoController == nil {
            videoController = PlaybackController(package: p)
        }
        if videoClock == nil {
            // The video decodes on its own clock; this tick keeps the controller's time and engine events current.
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickVideo() }
            }
            RunLoop.main.add(t, forMode: .common)
            videoClock = t
        }
        sync()
    }

    private func tickVideo() {
        let now = Date()
        defer { lastVideoTick = now }
        guard let c = videoController, !isSuspended, window != nil else { return }
        let before = c.state
        c.advance(by: lastVideoTick.map { now.timeIntervalSince($0) } ?? 0)
        if c.state != before { sync() } else { notifyIfChanged() }
    }

    /// Seconds into the video (video-only packages), for checks.
    public var videoTime: Double? { videoView?.currentTime }
    public var isVideoOnScreen: Bool { videoView?.isVideoOnScreen ?? false }
    #endif

    // MARK: Commands

    /// Applies a declarative command (validated against the package's declarations).
    public func send(_ command: ControlCommand) throws {
        if let d = sceneDriver {
            try d.withController { try $0.apply(command) }
            d.resetClock()
            d.applyNow()
            if case .seek(let t) = command { scene?.seekVideos(to: t) }
            if case .stop = command { scene?.seekVideos(to: 0) }
        } else if let c = videoController {
            try c.apply(command)
            #if canImport(AppKit)
            switch command {
            case .seek(let t): videoView?.seek(to: t)
            case .stop: videoView?.seek(to: 0)
            default: break
            }
            #endif
        } else {
            throw ControlError(message: "No package is loaded.")
        }
        sync()
    }

    public func play() { try? send(.play) }
    public func pause() { try? send(.pause) }
    public func stop() { try? send(.stop) }
    public func seek(to seconds: Double) { try? send(.seek(time: seconds)) }

    public func setParameter(_ id: String, _ value: AnimValue) throws {
        try send(.setParameter(id: id, value: value))
    }

    /// Sends a host event (`app.<name>` or `host.<name>`) to the package's triggers. Returns how many ran.
    /// Engine events (`package.*`, `timeline.*`) cannot be faked by a host.
    @discardableResult
    public func trigger(_ event: String) -> Int {
        guard TriggerSpec.isValidEventName(event), event.hasPrefix("app.") || event.hasPrefix("host.") else { return 0 }
        var n = 0
        if let d = sceneDriver {
            n = d.withController { $0.handle(event: event) }
            d.resetClock()
            d.applyNow()
        } else if let c = videoController {
            n = c.handle(event: event)
        }
        sync()
        return n
    }

    public var eventLog: [String] {
        if let d = sceneDriver { return d.withController { $0.eventLog } }
        return videoController?.eventLog ?? []
    }

    /// Frames rendered so far (scene packages): rises while playing, stays put while paused or suspended.
    public var renderedFrames: Int { sceneDriver?.frames ?? 0 }

    // MARK: State → renderers

    private var effectiveConditions: SystemConditions {
        followsSystemConditions ? observer.conditions : hostConditions
    }

    private func updateConditions() {
        let c = effectiveConditions
        sceneDriver?.withController { $0.conditions = c }
        videoController?.conditions = c
        sceneDriver?.applyNow()
        sync()
    }

    /// Brings SceneKit / AVFoundation in line with the controller: render only while playing and visible.
    private func sync() {
        let st = status
        let active = st.state == .playing && st.mode.isPlaying && !isSuspended && window != nil
        sceneDriver?.setAdvancing(active)
        if let v = scnView {
            if active && !v.isPlaying { sceneDriver?.resetClock() }
            v.isPlaying = active
            v.rendersContinuously = active
            if case .none = st.mode { v.isHidden = true } else { v.isHidden = false }
            scene?.setVideos(playing: active)
            if !active {
                sceneDriver?.applyNow()
                #if canImport(AppKit)
                v.needsDisplay = true
                #else
                v.setNeedsDisplay()
                #endif
            }
        }
        #if canImport(AppKit)
        if let v = videoView {
            switch st.mode {
            case .none: v.display = .none
            case .still(let reason): v.stillReason = reason; v.display = .still
            case .play: v.display = active ? .playing : .paused
            }
        }
        #endif
        notifyIfChanged()
    }

    private func notifyIfChanged() {
        let st = status
        if st.state != lastStatus?.state || st.mode != lastStatus?.mode || abs(st.time - (lastStatus?.time ?? -1)) > 0.2 {
            lastStatus = st
            onStatusChange?(st)
        }
    }

    #if canImport(AppKit)
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sync()
    }
    #else
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        sync()
    }
    #endif

    // MARK: Images

    /// The current frame of a scene package as drawn on screen.
    public func snapshot() -> CGImage? {
        guard let v = scnView else { return nil }
        #if canImport(AppKit)
        var rect = CGRect(origin: .zero, size: v.snapshot().size)
        return v.snapshot().cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return v.snapshot().cgImage
        #endif
    }

    /// Renders a scene package offscreen at a time (posters, thumbnails, checks). No window needed.
    public static func renderImage(of package: AnimationPackage, at time: Double, size: CGSize,
                                   parameters: [String: AnimValue] = [:]) -> CGImage? {
        guard let doc = package.entryScene else { return nil }
        return renderImage(of: doc, assetURL: { package.url(of: $0) }, at: time, size: size, parameters: parameters)
    }

    public static func renderImage(of doc: SceneDocument, assetURL: (String) -> URL?, at time: Double, size: CGSize,
                                   parameters: [String: AnimValue] = [:]) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let built = SceneKitScene(document: doc, assetURL: assetURL)
        built.applyStaticMaterials(doc)
        built.apply(SceneEvaluator.evaluate(doc, at: time, parameters: parameters), document: doc)
        let r = SCNRenderer(device: device, options: nil)
        r.scene = built.scene
        r.pointOfView = built.cameraNode
        let image = r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        built.tearDown()
        #if canImport(AppKit)
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return image.cgImage
        #endif
    }
}
#endif
