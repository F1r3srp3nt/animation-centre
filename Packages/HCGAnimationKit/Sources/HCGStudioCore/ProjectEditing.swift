//
//  ProjectEditing.swift
//  HCGStudioCore — Hakmi Capital Group
//
//  The edits Animation Studio's UI performs, as plain functions on the project, so they are unit-tested and the
//  app stays a thin view layer.
//

import Foundation
import HCGAnimationFormat

extension StudioProject {
    public static func new(name: String = "Untitled Animation") -> StudioProject {
        let scene = SceneDocument(id: "scene-main", name: "Main", duration: 4)
        return StudioProject(name: name, scene: scene)
    }

    // MARK: Objects

    @discardableResult
    public mutating func addObject(_ kind: GeometryKind, name: String? = nil, asset: String? = nil,
                                   parent: String? = nil) -> String {
        let id = StudioIDs.make("node")
        var g = Geometry(kind: kind, asset: asset)
        var material = Material()
        switch kind {
        case .box: g.chamfer = 0.04
        case .sphere: g.radius = 0.6
        case .cylinder, .cone: g.radius = 0.45; g.height = 1.2
        case .torus: g.radius = 0.6; g.pipeRadius = 0.18
        case .plane: g.width = 4; g.height = 4; material.color = RGBAColor(r: 0.2, g: 0.24, b: 0.3)
        case .videoPlane, .imagePlane:
            let m = asset.flatMap { self.asset($0)?.media }
            let aspect = (m.map { $0.width / max($0.height, 1) }) ?? 16.0 / 9.0
            g.height = 1.6; g.width = 1.6 * aspect
            material = Material(color: .white, metalness: 0, roughness: 1)
        }
        let count = scene.nodes.filter { $0.geometry?.kind == kind }.count
        let n = SceneNode(id: id, name: name ?? (count == 0 ? kind.title : "\(kind.title) \(count + 1)"), parent: parent,
                          geometry: g, material: material,
                          transform: Transform(position: kind == .plane ? Vec3(0, -0.8, 0) : .zero,
                                               rotation: kind == .plane ? Vec3(-90, 0, 0) : .zero))
        scene.nodes.append(n)
        return id
    }

    @discardableResult
    public mutating func addGroup(name: String = "Group") -> String {
        let id = StudioIDs.make("node")
        scene.nodes.append(SceneNode(id: id, name: name, geometry: nil))
        return id
    }

    /// Deletes an object, its tracks and bindings; its children move to its parent.
    public mutating func deleteObject(_ id: String) {
        guard let n = scene.node(id) else { return }
        for i in scene.nodes.indices where scene.nodes[i].parent == id { scene.nodes[i].parent = n.parent }
        scene.nodes.removeAll { $0.id == id }
        scene.tracks.removeAll { $0.node == id }
        scene.bindings.removeAll { $0.node == id }
    }

    public mutating func updateObject(_ id: String, _ change: (inout SceneNode) -> Void) {
        guard let i = scene.nodes.firstIndex(where: { $0.id == id }) else { return }
        change(&scene.nodes[i])
    }

    /// Re-parents an object, refusing cycles. Returns false if refused.
    @discardableResult
    public mutating func setParent(_ id: String, to parent: String?) -> Bool {
        if let p = parent {
            var cur: String? = p
            while let c = cur {
                if c == id { return false }
                cur = scene.node(c)?.parent
            }
        }
        updateObject(id) { $0.parent = parent }
        return true
    }

    // MARK: Keyframes

    /// Sets (or replaces, within 1 ms) a keyframe and keeps the track sorted.
    public mutating func setKeyframe(node: String, property: AnimatableProperty, time: Double, value: AnimValue,
                                     easing: Easing = .easeInOut) {
        let t = min(max(time, 0), scene.duration)
        let key = Keyframe(time: (t * 1000).rounded() / 1000, value: value, easing: easing)
        if let i = scene.tracks.firstIndex(where: { $0.node == node && $0.property == property }) {
            var k = scene.tracks[i].keyframes
            if let j = k.firstIndex(where: { abs($0.time - key.time) < 0.001 }) { k[j] = key } else { k.append(key) }
            k.sort { $0.time < $1.time }
            scene.tracks[i].keyframes = k
        } else {
            scene.tracks.append(Track(id: StudioIDs.make("track"), node: node, property: property, keyframes: [key]))
        }
    }

    /// Records the object's current value of `property` as a keyframe at `time` (the inspector's "Key" button).
    public mutating func keyCurrentValue(node: String, property: AnimatableProperty, time: Double, current: NodeValues) {
        let v: AnimValue
        switch property {
        case .position: v = .vector(current.position)
        case .rotation: v = .vector(current.rotation)
        case .scale: v = .vector(current.scale)
        case .opacity: v = .scalar(current.opacity)
        case .color: v = .color(current.color)
        case .visible: v = .bool(current.visible)
        case .playbackRate: return
        }
        setKeyframe(node: node, property: property, time: time, value: v)
    }

    public mutating func removeKeyframe(node: String, property: AnimatableProperty, time: Double) {
        guard let i = scene.tracks.firstIndex(where: { $0.node == node && $0.property == property }) else { return }
        scene.tracks[i].keyframes.removeAll { abs($0.time - time) < 0.001 }
        if scene.tracks[i].keyframes.isEmpty { scene.tracks.remove(at: i) }
    }

    public mutating func setDuration(_ d: Double) {
        let nd = min(max(d, 0.1), PackageLimits.standard.maxDuration)
        scene.duration = nd
        playback.duration = nd
        playback.stillTime = min(playback.stillTime, nd)
        for i in scene.tracks.indices { scene.tracks[i].keyframes.removeAll { $0.time > nd + 1e-9 } }
        scene.tracks.removeAll { $0.keyframes.isEmpty }
        for i in controls.triggers.indices {
            controls.triggers[i].actions = controls.triggers[i].actions.map {
                if case .seek(let t) = $0, t > nd { return .seek(time: nd) }
                return $0
            }
        }
    }

    // MARK: Parameters

    /// Exposes an object's colour as a package parameter hosts can change (`setParameter`).
    @discardableResult
    public mutating func exposeColorParameter(node: String, id: String = "accent", name: String = "Accent colour") -> String {
        let colour = scene.node(node)?.material.color ?? .white
        if controls.parameter(id) == nil {
            controls.parameters.append(ParameterSpec(id: id, name: name, type: .color, defaultValue: .color(colour)))
        }
        scene.bindings.removeAll { $0.parameter == id }
        scene.bindings.append(ParameterBinding(parameter: id, node: node, property: .color))
        return id
    }

    /// Adds a `speed` parameter bound to the playback rate.
    public mutating func exposeSpeedParameter() {
        if controls.parameter("speed") == nil {
            controls.parameters.append(ParameterSpec(id: "speed", name: "Speed", type: .scalar, defaultValue: .scalar(1),
                                                     min: 0.25, max: 4))
        }
        if !scene.bindings.contains(where: { $0.parameter == "speed" }) {
            scene.bindings.append(ParameterBinding(parameter: "speed", node: nil, property: .playbackRate))
        }
    }

    // MARK: Assets

    public mutating func addAsset(_ a: ProjectAsset) { assets.append(a) }

    /// Removes an asset and every object or background that uses it.
    public mutating func removeAsset(_ id: String) {
        for n in scene.nodes where n.geometry?.asset == id { deleteObject(n.id) }
        if scene.background.asset == id { scene.background.asset = nil }
        assets.removeAll { $0.id == id }
    }
}

/// The values the inspector shows (evaluated at the playhead).
public struct NodeValues: Equatable, Sendable {
    public var position: Vec3, rotation: Vec3, scale: Vec3, opacity: Double, color: RGBAColor, visible: Bool
    public init(position: Vec3, rotation: Vec3, scale: Vec3, opacity: Double, color: RGBAColor, visible: Bool) {
        self.position = position; self.rotation = rotation; self.scale = scale; self.opacity = opacity
        self.color = color; self.visible = visible
    }
}
