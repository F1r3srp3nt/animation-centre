//
//  SceneDocument.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  A declarative 3D scene with a keyframe timeline (`com.hakmicapitalgroup.animation-scene`, format version 1).
//  Pure data: primitives, materials, transforms, lights, a camera, keyframe tracks and parameter bindings. There is
//  no script, expression or shader source anywhere in the format, so nothing in a package is ever executed.
//

import Foundation

public enum SceneFormat {
    public static let identifier = "com.hakmicapitalgroup.animation-scene"
    public static let version = 1
}

public enum GeometryKind: String, CaseIterable, Sendable, Codable {
    case box, sphere, cylinder, cone, torus, plane
    /// A flat plane showing a video asset (2D media inside the 3D scene).
    case videoPlane
    /// A flat plane showing an image asset.
    case imagePlane

    public var title: String {
        switch self {
        case .box: return "Box"
        case .sphere: return "Sphere"
        case .cylinder: return "Cylinder"
        case .cone: return "Cone"
        case .torus: return "Torus"
        case .plane: return "Plane"
        case .videoPlane: return "Video Plane"
        case .imagePlane: return "Image Plane"
        }
    }

    public var usesAsset: Bool { self == .videoPlane || self == .imagePlane }
}

/// Dimensions in metres. Each kind reads the fields it needs: box (width, height, depth, chamfer), sphere (radius),
/// cylinder / cone (radius, height), torus (radius, pipeRadius), planes (width, height).
public struct Geometry: Equatable, Sendable, Codable {
    public var kind: GeometryKind
    public var width: Double = 1
    public var height: Double = 1
    public var depth: Double = 1
    public var radius: Double = 0.5
    public var pipeRadius: Double = 0.15
    public var chamfer: Double = 0
    /// Asset id for video and image planes.
    public var asset: String?

    public init(kind: GeometryKind, width: Double = 1, height: Double = 1, depth: Double = 1, radius: Double = 0.5,
                pipeRadius: Double = 0.15, chamfer: Double = 0, asset: String? = nil) {
        self.kind = kind; self.width = width; self.height = height; self.depth = depth; self.radius = radius
        self.pipeRadius = pipeRadius; self.chamfer = chamfer; self.asset = asset
    }

    enum CodingKeys: String, CodingKey { case kind, width, height, depth, radius, pipeRadius, chamfer, asset }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(GeometryKind.self, forKey: .kind)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 1
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 1
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0.5
        pipeRadius = try c.decodeIfPresent(Double.self, forKey: .pipeRadius) ?? 0.15
        chamfer = try c.decodeIfPresent(Double.self, forKey: .chamfer) ?? 0
        asset = try c.decodeIfPresent(String.self, forKey: .asset)
    }

    var dimensions: [Double] { [width, height, depth, radius, pipeRadius, chamfer] }
}

public struct Material: Equatable, Sendable, Codable {
    public var color: RGBAColor
    public var metalness: Double
    public var roughness: Double
    public var emission: RGBAColor?

    public init(color: RGBAColor = RGBAColor(r: 0.85, g: 0.66, b: 0.2), metalness: Double = 0.1,
                roughness: Double = 0.45, emission: RGBAColor? = nil) {
        self.color = color; self.metalness = metalness; self.roughness = roughness; self.emission = emission
    }

    enum CodingKeys: String, CodingKey { case color, metalness, roughness, emission }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(RGBAColor.self, forKey: .color) ?? .white
        metalness = try c.decodeIfPresent(Double.self, forKey: .metalness) ?? 0
        roughness = try c.decodeIfPresent(Double.self, forKey: .roughness) ?? 0.5
        emission = try c.decodeIfPresent(RGBAColor.self, forKey: .emission)
    }
}

/// Position in metres, rotation as Euler angles in degrees (applied X, then Y, then Z — SceneKit's convention),
/// scale factors.
public struct Transform: Equatable, Sendable, Codable {
    public var position: Vec3
    public var rotation: Vec3
    public var scale: Vec3

    public init(position: Vec3 = .zero, rotation: Vec3 = .zero, scale: Vec3 = .one) {
        self.position = position; self.rotation = rotation; self.scale = scale
    }

    public static let identity = Transform()

    enum CodingKeys: String, CodingKey { case position, rotation, scale }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decodeIfPresent(Vec3.self, forKey: .position) ?? .zero
        rotation = try c.decodeIfPresent(Vec3.self, forKey: .rotation) ?? .zero
        scale = try c.decodeIfPresent(Vec3.self, forKey: .scale) ?? .one
    }
}

public struct SceneNode: Equatable, Sendable, Codable, Identifiable {
    /// Stable id: assigned once when the object is created in Animation Studio and kept across saves and exports.
    public var id: String
    public var name: String
    public var parent: String?
    /// nil = an empty group node.
    public var geometry: Geometry?
    public var material: Material
    public var transform: Transform
    public var opacity: Double
    public var visible: Bool

    public init(id: String, name: String, parent: String? = nil, geometry: Geometry?, material: Material = Material(),
                transform: Transform = .identity, opacity: Double = 1, visible: Bool = true) {
        self.id = id; self.name = name; self.parent = parent; self.geometry = geometry; self.material = material
        self.transform = transform; self.opacity = opacity; self.visible = visible
    }

    enum CodingKeys: String, CodingKey { case id, name, parent, geometry, material, transform, opacity, visible }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        geometry = try c.decodeIfPresent(Geometry.self, forKey: .geometry)
        material = try c.decodeIfPresent(Material.self, forKey: .material) ?? Material()
        transform = try c.decodeIfPresent(Transform.self, forKey: .transform) ?? .identity
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
    }
}

/// The properties a track or a parameter binding may drive.
public enum AnimatableProperty: String, CaseIterable, Sendable, Codable {
    case position = "transform.position"
    case rotation = "transform.rotation"
    case scale = "transform.scale"
    case opacity = "opacity"
    case color = "material.color"
    case visible = "visible"
    /// Only for parameter bindings: multiplies the playback rate (no node).
    case playbackRate = "playback.rate"

    public var valueKind: AnimValue.Kind {
        switch self {
        case .position, .rotation, .scale: return .vector
        case .opacity, .playbackRate: return .scalar
        case .color: return .color
        case .visible: return .bool
        }
    }

    public var title: String {
        switch self {
        case .position: return "Position"
        case .rotation: return "Rotation"
        case .scale: return "Scale"
        case .opacity: return "Opacity"
        case .color: return "Colour"
        case .visible: return "Visible"
        case .playbackRate: return "Playback rate"
        }
    }

    /// Properties keyframe tracks can animate (playback rate is a binding target only).
    public static let trackable: [AnimatableProperty] = [.position, .rotation, .scale, .opacity, .color, .visible]
}

public enum Easing: String, CaseIterable, Sendable, Codable {
    case linear, step, easeIn, easeOut, easeInOut
}

public struct Keyframe: Equatable, Sendable, Codable {
    public var time: Double
    public var value: AnimValue
    /// Easing of the segment that starts at this keyframe.
    public var easing: Easing

    public init(time: Double, value: AnimValue, easing: Easing = .easeInOut) {
        self.time = time; self.value = value; self.easing = easing
    }

    enum CodingKeys: String, CodingKey { case time, value, easing }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = try c.decode(Double.self, forKey: .time)
        value = try c.decode(AnimValue.self, forKey: .value)
        easing = try c.decodeIfPresent(Easing.self, forKey: .easing) ?? .linear
    }
}

public struct Track: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var node: String
    public var property: AnimatableProperty
    /// Sorted by time, unique times.
    public var keyframes: [Keyframe]

    public init(id: String, node: String, property: AnimatableProperty, keyframes: [Keyframe]) {
        self.id = id; self.node = node; self.property = property; self.keyframes = keyframes
    }
}

public struct CameraSpec: Equatable, Sendable, Codable {
    public var position: Vec3
    public var target: Vec3
    /// Vertical field of view in degrees.
    public var fieldOfView: Double

    public init(position: Vec3 = Vec3(0, 1.6, 6), target: Vec3 = .zero, fieldOfView: Double = 45) {
        self.position = position; self.target = target; self.fieldOfView = fieldOfView
    }
}

public enum LightKind: String, CaseIterable, Sendable, Codable { case ambient, directional, omni }

public struct LightSpec: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var kind: LightKind
    public var color: RGBAColor
    /// Lumens-like intensity as SceneKit uses it (1000 = neutral).
    public var intensity: Double
    public var position: Vec3
    /// Degrees, for directional lights.
    public var rotation: Vec3

    public init(id: String, kind: LightKind, color: RGBAColor = .white, intensity: Double = 1000,
                position: Vec3 = .zero, rotation: Vec3 = .zero) {
        self.id = id; self.kind = kind; self.color = color; self.intensity = intensity
        self.position = position; self.rotation = rotation
    }
}

public struct SceneBackground: Equatable, Sendable, Codable {
    public var color: RGBAColor
    /// Optional video or image asset drawn behind the scene (fills the view).
    public var asset: String?

    public init(color: RGBAColor = RGBAColor(r: 0.03, g: 0.05, b: 0.08), asset: String? = nil) {
        self.color = color; self.asset = asset
    }
}

/// Drives a property from a package parameter (declared in the manifest's `controls.parameters`).
public struct ParameterBinding: Equatable, Sendable, Codable {
    public var parameter: String
    /// nil only for `playback.rate`.
    public var node: String?
    public var property: AnimatableProperty

    public init(parameter: String, node: String?, property: AnimatableProperty) {
        self.parameter = parameter; self.node = node; self.property = property
    }
}

public struct SceneDocument: Equatable, Sendable, Codable {
    public var format: String = SceneFormat.identifier
    public var formatVersion: Int = SceneFormat.version
    public var id: String
    public var name: String
    /// Seconds. Keyframes live in 0…duration.
    public var duration: Double
    public var frameRate: Int
    public var background: SceneBackground
    public var camera: CameraSpec
    public var lights: [LightSpec]
    public var nodes: [SceneNode]
    public var tracks: [Track]
    public var bindings: [ParameterBinding]

    public init(id: String, name: String, duration: Double = 4, frameRate: Int = 60,
                background: SceneBackground = SceneBackground(), camera: CameraSpec = CameraSpec(),
                lights: [LightSpec] = SceneDocument.defaultLights, nodes: [SceneNode] = [], tracks: [Track] = [],
                bindings: [ParameterBinding] = []) {
        self.id = id; self.name = name; self.duration = duration; self.frameRate = frameRate
        self.background = background; self.camera = camera; self.lights = lights; self.nodes = nodes
        self.tracks = tracks; self.bindings = bindings
    }

    enum CodingKeys: String, CodingKey {
        case format, formatVersion, id, name, duration, frameRate, background, camera, lights, nodes, tracks, bindings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        duration = try c.decode(Double.self, forKey: .duration)
        frameRate = try c.decodeIfPresent(Int.self, forKey: .frameRate) ?? 60
        background = try c.decodeIfPresent(SceneBackground.self, forKey: .background) ?? SceneBackground()
        camera = try c.decodeIfPresent(CameraSpec.self, forKey: .camera) ?? CameraSpec()
        lights = try c.decodeIfPresent([LightSpec].self, forKey: .lights) ?? []
        nodes = try c.decodeIfPresent([SceneNode].self, forKey: .nodes) ?? []
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        bindings = try c.decodeIfPresent([ParameterBinding].self, forKey: .bindings) ?? []
    }

    public static let defaultLights: [LightSpec] = [
        LightSpec(id: "light-ambient", kind: .ambient, color: RGBAColor(r: 0.55, g: 0.6, b: 0.7), intensity: 400),
        LightSpec(id: "light-key", kind: .directional, color: .white, intensity: 1200, rotation: Vec3(-45, 35, 0)),
    ]

    public func node(_ id: String) -> SceneNode? { nodes.first { $0.id == id } }
    public func tracks(for node: String) -> [Track] { tracks.filter { $0.node == node } }

    /// Asset ids the scene refers to (planes and background).
    public var referencedAssets: Set<String> {
        var s = Set(nodes.compactMap { $0.geometry?.asset })
        if let b = background.asset { s.insert(b) }
        return s
    }

    public var keyframeCount: Int { tracks.reduce(0) { $0 + $1.keyframes.count } }
}
