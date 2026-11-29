//
//  Viewport.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  The 3D viewport: the project's scene through the same SceneKit adapter the players use, so what you see here is
//  what Animation Center - macOS and embedded players show. Drag to orbit, scroll to zoom, click to select.
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPlayer
import HCGStudioCore
import SceneKit
import SwiftUI

struct Viewport: NSViewRepresentable {
    @ObservedObject var model: StudioModel
    @ObservedObject var transport: Transport

    /// The live viewport (self-test snapshots).
    @MainActor static weak var current: SCNView?

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = 60
        v.rendersContinuously = false
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        v.addGestureRecognizer(click)
        Viewport.current = v
        context.coordinator.update(v, time: transport.time, playing: transport.isPlaying)
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        context.coordinator.update(v, time: transport.time, playing: transport.isPlaying)
    }

    @MainActor
    final class Coordinator: NSObject {
        let model: StudioModel
        private var built: SceneKitScene?
        private var version = -1
        private var outline: SCNNode?
        private var outlined: String?

        init(model: StudioModel) { self.model = model }

        func update(_ v: SCNView, time: Double, playing: Bool) {
            let doc = model.project.scene
            if version != model.structureVersion || built == nil {
                let previousCamera = built?.cameraNode.presentation.transform
                built?.tearDown()
                let folder = model.folder
                let project = model.project
                let b = SceneKitScene(document: doc, assetURL: { id in
                    project.asset(id).map { HCGStudioCoreBridge.assetURL($0, folder) }
                })
                b.applyStaticMaterials(doc)
                if let t = previousCamera, version >= 0 { b.cameraNode.transform = t }
                v.scene = b.scene
                v.pointOfView = b.cameraNode
                v.backgroundColor = doc.background.color.platformColor
                built = b
                version = model.structureVersion
                outline = nil
                outlined = nil
            }
            guard let b = built else { return }
            b.apply(SceneEvaluator.evaluate(doc, at: time, parameters: model.defaultParameters), document: doc)
            b.setVideos(playing: playing)
            if !playing { b.seekVideos(to: time) }
            updateOutline(b)
            v.needsDisplay = true
        }

        private func updateOutline(_ b: SceneKitScene) {
            let sel = model.selection
            if sel == outlined, outline?.parent != nil { return }
            outline?.removeFromParentNode()
            outline = nil
            outlined = sel
            guard let id = sel, let node = b.nodes[id], node.geometry != nil else { return }
            let (mn, mx) = node.boundingBox
            let pad: CGFloat = 0.03
            let box = SCNBox(width: CGFloat(mx.x - mn.x) + pad, height: CGFloat(mx.y - mn.y) + pad,
                             length: max(CGFloat(mx.z - mn.z), 0.01) + pad, chamferRadius: 0)
            let m = SCNMaterial()
            m.fillMode = .lines
            m.lightingModel = .constant
            m.diffuse.contents = NSColor(srgbRed: 1, green: 0.78, blue: 0.2, alpha: 1)
            m.isDoubleSided = true
            box.materials = [m]
            let o = SCNNode(geometry: box)
            o.name = "hcg-selection-outline"
            o.position = SCNVector3((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, (mn.z + mx.z) / 2)
            node.addChildNode(o)
            outline = o
        }

        @objc func clicked(_ g: NSClickGestureRecognizer) {
            guard let v = g.view as? SCNView, let b = built else { return }
            let p = g.location(in: v)
            let hits = v.hitTest(p, options: [SCNHitTestOption.searchMode: SCNHitTestSearchMode.closest.rawValue])
            for h in hits {
                var n: SCNNode? = h.node
                while let cur = n {
                    if let name = cur.name, b.nodes[name] != nil { model.selection = name; return }
                    n = cur.parent
                }
            }
            model.selection = nil
        }
    }
}

enum HCGStudioCoreBridge {
    static func assetURL(_ a: ProjectAsset, _ folder: URL) -> URL { ProjectStore.assetURL(a, in: folder) }
}
