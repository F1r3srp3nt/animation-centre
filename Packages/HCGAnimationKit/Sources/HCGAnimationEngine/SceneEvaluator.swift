//
//  SceneEvaluator.swift
//  HCGAnimationEngine — Hakmi Capital Group
//
//  Evaluates a scene at a time: keyframe tracks, then parameter bindings, on top of each object's base values.
//  No renderer here: the result is plain values that a SceneKit, RealityKit or any other adapter applies. The same
//  numbers on macOS, iOS and Linux (tested on Linux).
//

import Foundation
import HCGAnimationFormat

public struct NodeState: Equatable, Sendable {
    public var position: Vec3
    public var rotation: Vec3
    public var scale: Vec3
    public var opacity: Double
    public var color: RGBAColor
    public var visible: Bool

    public init(_ n: SceneNode) {
        position = n.transform.position; rotation = n.transform.rotation; scale = n.transform.scale
        opacity = n.opacity; color = n.material.color; visible = n.visible
    }
}

public struct EvaluatedScene: Equatable, Sendable {
    public var time: Double
    public var nodes: [String: NodeState]
    /// Product of every `playback.rate` binding (1 when none).
    public var rateMultiplier: Double
}

public enum Ease {
    public static func apply(_ e: Easing, _ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        switch e {
        case .linear: return x
        case .step: return 0
        case .easeIn: return x * x * x
        case .easeOut: let y = 1 - x; return 1 - y * y * y
        case .easeInOut: return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        }
    }

    public static func mix(_ a: AnimValue, _ b: AnimValue, _ t: Double) -> AnimValue {
        switch (a, b) {
        case (.scalar(let x), .scalar(let y)): return .scalar(x + (y - x) * t)
        case (.vector(let x), .vector(let y)): return .vector(x + (y - x) * t)
        case (.color(let x), .color(let y)):
            return .color(RGBAColor(r: x.r + (y.r - x.r) * t, g: x.g + (y.g - x.g) * t,
                                    b: x.b + (y.b - x.b) * t, a: x.a + (y.a - x.a) * t))
        case (.bool(let x), .bool(let y)): return .bool(t >= 1 ? y : x)
        default: return t < 1 ? a : b
        }
    }
}

public enum SceneEvaluator {
    /// Value of a track at `time` (held before the first and after the last keyframe).
    public static func value(of track: Track, at time: Double) -> AnimValue? {
        let k = track.keyframes
        guard let first = k.first, let last = k.last else { return nil }
        if time <= first.time { return first.value }
        if time >= last.time { return last.value }
        // Binary search for the segment [lo, lo+1] containing time.
        var lo = 0, hi = k.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if k[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = k[lo], b = k[hi]
        let span = b.time - a.time
        let t = span > 0 ? (time - a.time) / span : 1
        return Ease.mix(a.value, b.value, Ease.apply(a.easing, t))
    }

    public static func evaluate(_ scene: SceneDocument, at time: Double, parameters: [String: AnimValue] = [:]) -> EvaluatedScene {
        var states: [String: NodeState] = [:]
        states.reserveCapacity(scene.nodes.count)
        for n in scene.nodes { states[n.id] = NodeState(n) }
        for tr in scene.tracks {
            guard var s = states[tr.node], let v = value(of: tr, at: time) else { continue }
            apply(v, to: tr.property, of: &s)
            states[tr.node] = s
        }
        var rate = 1.0
        for b in scene.bindings {
            guard let v = parameters[b.parameter] else { continue }
            if b.property == .playbackRate {
                if let r = v.scalar, r.isFinite, r > 0 { rate *= r }
                continue
            }
            guard let id = b.node, var s = states[id] else { continue }
            apply(v, to: b.property, of: &s)
            states[id] = s
        }
        return EvaluatedScene(time: time, nodes: states, rateMultiplier: rate)
    }

    static func apply(_ v: AnimValue, to p: AnimatableProperty, of s: inout NodeState) {
        switch (p, v) {
        case (.position, .vector(let x)): s.position = x
        case (.rotation, .vector(let x)): s.rotation = x
        case (.scale, .vector(let x)): s.scale = x
        case (.opacity, .scalar(let x)): s.opacity = min(max(x, 0), 1)
        case (.color, .color(let x)): s.color = x
        case (.visible, .bool(let x)): s.visible = x
        default: break
        }
    }
}
