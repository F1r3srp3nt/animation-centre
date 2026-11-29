//
//  SceneKitAdapter.swift
//  HCGAnimationPlayer — Hakmi Capital Group
//
//  The SceneKit renderer adapter: turns a SceneDocument into an SCNScene and applies the engine's evaluated values
//  each frame. This is the only file that knows SceneKit's node types; the timeline, controls and policies live in
//  HCGAnimationEngine. SceneKit is soft-deprecated by Apple since the 26 SDKs (still supported, maintenance mode);
//  a RealityKit adapter can replace this file without touching the engine or the format
//  (docs/MACOS-SYSTEM-SURFACES.md, docs/ARCHITECTURE.md).
//

#if canImport(SceneKit)
import AVFoundation
import Foundation
import HCGAnimationEngine
import HCGAnimationFormat
import SceneKit
#if canImport(AppKit)
import AppKit
public typealias PlatformColor = NSColor
public typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformColor = UIColor
public typealias PlatformView = UIView
#endif

extension RGBAColor {
    public var platformColor: PlatformColor {
        #if canImport(AppKit)
        return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
        #else
        return UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
        #endif
    }
}

extension Vec3 {
    var scn: SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }
    /// Degrees → SceneKit euler angles (radians).
    var radians: SCNVector3 { SCNVector3(Float(x * .pi / 180), Float(y * .pi / 180), Float(z * .pi / 180)) }
}

/// A SceneKit scene built from a scene document, with handles to everything the engine animates.
public final class SceneKitScene {
    public let scene: SCNScene
    public let cameraNode: SCNNode
    /// Scene object id → node.
    public private(set) var nodes: [String: SCNNode] = [:]
    private var materials: [String: SCNMaterial] = [:]
    /// Looping, muted video players for video planes and a video background.
    public private(set) var videoPlayers: [AVPlayer] = []
    private var loopObservers: [NSObjectProtocol] = []
    /// Asset ids that could not be loaded (shown as a grey plane instead).
    public private(set) var missingAssets: [String] = []

    /// `assetURL` resolves an asset id to a local file (package folder or project folder).
    public init(document: SceneDocument, assetURL: (String) -> URL?) {
        scene = SCNScene()
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(document.camera.fieldOfView)
        cam.zNear = 0.05
        cam.zFar = 500
        cam.wantsHDR = false
        cameraNode = SCNNode()
        cameraNode.name = "hcg-camera"
        cameraNode.camera = cam
        cameraNode.position = document.camera.position.scn
        cameraNode.look(at: document.camera.target.scn)
        scene.rootNode.addChildNode(cameraNode)

        scene.background.contents = document.background.color.platformColor
        if let bg = document.background.asset, let url = assetURL(bg) {
            if Self.isVideo(url) {
                scene.background.contents = makeVideo(url)
            } else {
                scene.background.contents = url
            }
        }

        for l in document.lights {
            let light = SCNLight()
            switch l.kind {
            case .ambient: light.type = .ambient
            case .directional: light.type = .directional
            case .omni: light.type = .omni
            }
            light.color = l.color.platformColor
            light.intensity = CGFloat(l.intensity)
            let n = SCNNode()
            n.name = l.id
            n.light = light
            n.position = l.position.scn
            n.eulerAngles = l.rotation.radians
            scene.rootNode.addChildNode(n)
        }

        for d in document.nodes {
            let n = SCNNode()
            n.name = d.id
            if let g = d.geometry {
                let geometry = makeGeometry(g)
                let m = SCNMaterial()
                m.lightingModel = .physicallyBased
                m.isDoubleSided = g.kind == .plane || g.kind.usesAsset
                if g.kind.usesAsset {
                    m.lightingModel = .constant
                    if let id = g.asset, let url = assetURL(id) {
                        m.diffuse.contents = g.kind == .videoPlane ? makeVideo(url) : url
                    } else {
                        missingAssets.append(g.asset ?? "?")
                        m.diffuse.contents = PlatformColor.gray
                    }
                }
                geometry.materials = [m]
                n.geometry = geometry
                materials[d.id] = m
            }
            nodes[d.id] = n
        }
        for d in document.nodes {
            guard let n = nodes[d.id] else { continue }
            if let p = d.parent, let parent = nodes[p] { parent.addChildNode(n) } else { scene.rootNode.addChildNode(n) }
        }
        apply(SceneEvaluator.evaluate(document, at: 0), document: document)
    }

    static func isVideo(_ url: URL) -> Bool { ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) }

    /// One player with one item, looped by seeking back: SceneKit binds its video texture to the item that is
    /// current when the material is assigned, so the item must never be swapped (AVPlayerLooper swaps items).
    private func makeVideo(_ url: URL) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        let token = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) {
            [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
        loopObservers.append(token)
        videoPlayers.append(player)
        return player
    }

    private func makeGeometry(_ g: Geometry) -> SCNGeometry {
        let f = { (v: Double) in CGFloat(v) }
        switch g.kind {
        case .box: return SCNBox(width: f(g.width), height: f(g.height), length: f(g.depth), chamferRadius: f(g.chamfer))
        case .sphere:
            let s = SCNSphere(radius: f(g.radius)); s.segmentCount = 64; return s
        case .cylinder: return SCNCylinder(radius: f(g.radius), height: f(g.height))
        case .cone: return SCNCone(topRadius: 0, bottomRadius: f(g.radius), height: f(g.height))
        case .torus: return SCNTorus(ringRadius: f(g.radius), pipeRadius: f(g.pipeRadius))
        case .plane, .videoPlane, .imagePlane: return SCNPlane(width: f(g.width), height: f(g.height))
        }
    }

    /// Applies evaluated values. Safe from SceneKit's render callback or the main thread.
    public func apply(_ e: EvaluatedScene, document: SceneDocument) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        for (id, s) in e.nodes {
            guard let n = nodes[id] else { continue }
            n.position = s.position.scn
            n.eulerAngles = s.rotation.radians
            n.scale = s.scale.scn
            n.opacity = CGFloat(s.opacity)
            n.isHidden = !s.visible
            if let m = materials[id], m.lightingModel != .constant {
                m.diffuse.contents = s.color.platformColor
            }
        }
        SCNTransaction.commit()
        _ = document
    }

    /// Material settings that are not animated (applied once).
    public func applyStaticMaterials(_ document: SceneDocument) {
        for d in document.nodes {
            guard let m = materials[d.id], m.lightingModel != .constant else { continue }
            m.metalness.contents = NSNumber(value: d.material.metalness)
            m.roughness.contents = NSNumber(value: d.material.roughness)
            if let e = d.material.emission { m.emission.contents = e.platformColor }
        }
    }

    public func setVideos(playing: Bool) {
        for p in videoPlayers {
            if playing { if p.rate == 0 { p.play() } } else { p.pause() }
        }
    }

    public func seekVideos(to seconds: Double) {
        for p in videoPlayers {
            guard let d = p.currentItem?.duration.seconds, d.isFinite, d > 0 else { continue }
            p.seek(to: CMTime(seconds: seconds.truncatingRemainder(dividingBy: d), preferredTimescale: 600),
                   toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    public func tearDown() {
        for p in videoPlayers { p.pause(); p.replaceCurrentItem(with: nil) }
        for t in loopObservers { NotificationCenter.default.removeObserver(t) }
        videoPlayers = []
        loopObservers = []
    }
}

/// Drives one scene: owns the playback controller behind a lock, advances it from SceneKit's render loop and applies
/// the evaluated frame. Commands from the host arrive on the main thread; frames on SceneKit's render thread.
final class SceneDriver: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    let document: SceneDocument
    let built: SceneKitScene
    private let lock = NSLock()
    private let controller: PlaybackController
    private var lastTime: TimeInterval?
    private var lastState: PlaybackState
    /// Frames rendered (for self-checks: proves rendering runs, and stops when paused).
    private(set) var renderedFrames = 0
    /// Called on the main thread when the engine changes state by itself (timeline ended, trigger).
    var onEngineChange: (() -> Void)?

    init(document: SceneDocument, built: SceneKitScene, controller: PlaybackController) {
        self.document = document; self.built = built; self.controller = controller
        lastState = controller.state
        super.init()
        built.applyStaticMaterials(document)
    }

    func withController<T>(_ body: (PlaybackController) throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body(controller)
    }

    /// Whether frames may advance the clock. False while suspended (locked screen, covered window, no window): a frame
    /// SceneKit draws anyway then shows the same time, so it does not schedule further frames.
    private var advancing = false

    func setAdvancing(_ on: Bool) {
        lock.lock()
        if on != advancing { lastTime = nil }
        advancing = on
        lock.unlock()
    }

    /// Forget the frame clock (after a pause), so the next frame does not jump.
    func resetClock() { lock.lock(); lastTime = nil; lock.unlock() }

    /// Evaluates and applies the current display time (paused, still, seek).
    func applyNow() {
        lock.lock()
        let t = controller.displayTime
        let params = controller.parameters
        lock.unlock()
        built.apply(SceneEvaluator.evaluate(document, at: t, parameters: params), document: document)
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        // Long gaps (a hitch, a debugger) never jump more than a quarter second.
        let dt = advancing ? (lastTime.map { min(max(time - $0, 0), 0.25) } ?? 0) : 0
        lastTime = advancing ? time : nil
        controller.advance(by: dt)
        let t = controller.displayTime
        let params = controller.parameters
        let e = SceneEvaluator.evaluate(document, at: t, parameters: params)
        controller.rateMultiplier = e.rateMultiplier
        let changed = controller.state != lastState
        lastState = controller.state
        renderedFrames += 1
        lock.unlock()
        built.apply(e, document: document)
        if changed { DispatchQueue.main.async { [weak self] in self?.onEngineChange?() } }
    }

    var frames: Int { lock.lock(); defer { lock.unlock() }; return renderedFrames }
}
#endif
