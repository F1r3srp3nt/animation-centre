//
//  SceneValidator.swift
//  HCGAnimationFormat — Hakmi Capital Group
//

import Foundation
import HCGAnimationPack

public enum SceneValidator {
    /// Validates a scene on its own (Animation Studio checks projects with this before saving and exporting).
    /// `assetKinds` maps the asset ids the scene may use to their kinds; `parameters` are the declared parameters.
    public static func validate(_ s: SceneDocument, assetKinds: [String: AssetKind], parameters: [ParameterSpec],
                                limits: PackageLimits = .standard) throws {
        let what = "Scene \(s.id)"
        guard s.format == SceneFormat.identifier else { throw PackError(.notAPreset, "\(what) is not an HCG animation scene.") }
        guard s.formatVersion >= 1, s.formatVersion <= SceneFormat.version else {
            throw PackError(.unsupportedVersion, "\(what) uses scene format \(s.formatVersion); update to use it.")
        }
        guard s.duration > 0, s.duration <= limits.maxDuration, s.duration.isFinite else {
            throw PackError(.invalidValue, "\(what): duration must be 0–\(Int(limits.maxDuration)) s.")
        }
        guard (1...240).contains(s.frameRate) else { throw PackError(.invalidValue, "\(what): frameRate must be 1–240.") }
        guard s.nodes.count <= limits.maxNodes else { throw PackError(.limitExceeded, "\(what) has more than \(limits.maxNodes) objects.") }
        guard s.keyframeCount <= limits.maxKeyframes else {
            throw PackError(.limitExceeded, "\(what) has more than \(limits.maxKeyframes) keyframes.")
        }
        guard s.lights.count <= 16 else { throw PackError(.limitExceeded, "\(what) has more than 16 lights.") }
        guard s.camera.position.isFinite, s.camera.target.isFinite, (5...150).contains(s.camera.fieldOfView) else {
            throw PackError(.invalidValue, "\(what): the camera needs finite positions and a field of view of 5–150°.")
        }
        for l in s.lights {
            guard l.position.isFinite, l.rotation.isFinite, l.intensity.isFinite, l.intensity >= 0, l.intensity <= 100_000 else {
                throw PackError(.invalidValue, "\(what): light \(l.id) has invalid numbers.")
            }
        }
        if let b = s.background.asset {
            guard let k = assetKinds[b], k == .video || k == .image else {
                throw PackError(.dependency, "\(what): the background \(b) must be a video or image asset of this package.")
            }
        }

        var ids = Set<String>()
        for n in s.nodes {
            guard PackageReader.isValidID(n.id), ids.insert(n.id).inserted else {
                throw PackError(.invalidValue, "\(what): object id \(n.id) is not allowed or repeated.")
            }
            guard n.name.utf16.count <= 120 else { throw PackError(.invalidValue, "\(what): object names are at most 120 characters.") }
            let t = n.transform
            guard t.position.isFinite, t.rotation.isFinite, t.scale.isFinite, n.opacity.isFinite, (0...1).contains(n.opacity) else {
                throw PackError(.invalidValue, "\(what): object \(n.name) has invalid transform or opacity numbers.")
            }
            guard n.material.metalness.isFinite, n.material.roughness.isFinite,
                  (0...1).contains(n.material.metalness), (0...1).contains(n.material.roughness) else {
                throw PackError(.invalidValue, "\(what): object \(n.name) needs metalness and roughness of 0–1.")
            }
            if let g = n.geometry {
                guard g.dimensions.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 10_000 }) else {
                    throw PackError(.invalidValue, "\(what): object \(n.name) has invalid dimensions.")
                }
                if g.kind.usesAsset {
                    let want: AssetKind = g.kind == .videoPlane ? .video : .image
                    guard let a = g.asset, assetKinds[a] == want else {
                        throw PackError(.dependency, "\(what): \(n.name) needs a \(want.rawValue) asset of this package.")
                    }
                } else if g.asset != nil {
                    throw PackError(.invalidValue, "\(what): \(g.kind.title) objects do not use an asset.")
                }
            }
        }
        // Parents exist and form a tree.
        let parents = Dictionary(uniqueKeysWithValues: s.nodes.map { ($0.id, $0.parent) })
        for n in s.nodes {
            var seen: Set<String> = [n.id]
            var p = n.parent
            while let cur = p {
                guard parents.keys.contains(cur) else { throw PackError(.invalidValue, "\(what): \(n.name)'s parent \(cur) does not exist.") }
                guard seen.insert(cur).inserted else { throw PackError(.invalidValue, "\(what): objects are parented in a circle.") }
                p = parents[cur] ?? nil
            }
        }
        // Tracks.
        var trackKeys = Set<String>()
        for tr in s.tracks {
            guard PackageReader.isValidID(tr.id) else { throw PackError(.invalidValue, "\(what): track id \(tr.id) is not allowed.") }
            guard ids.contains(tr.node) else { throw PackError(.invalidValue, "\(what): track \(tr.id) animates a missing object.") }
            guard tr.property != .playbackRate else { throw PackError(.invalidValue, "\(what): playback.rate cannot be keyframed.") }
            guard trackKeys.insert(tr.node + "|" + tr.property.rawValue).inserted else {
                throw PackError(.invalidValue, "\(what): \(tr.property.rawValue) of \(tr.node) has two tracks.")
            }
            guard !tr.keyframes.isEmpty else { throw PackError(.invalidValue, "\(what): track \(tr.id) has no keyframes.") }
            var last = -Double.infinity
            for k in tr.keyframes {
                guard k.time.isFinite, k.time >= 0, k.time <= s.duration + 1e-9 else {
                    throw PackError(.invalidValue, "\(what): track \(tr.id) has a keyframe outside 0–\(s.duration) s.")
                }
                guard k.time > last else { throw PackError(.invalidValue, "\(what): track \(tr.id) keyframes must be in time order.") }
                last = k.time
                guard k.value.kind == tr.property.valueKind, k.value.isFinite else {
                    throw PackError(.invalidValue, "\(what): track \(tr.id) (\(tr.property.rawValue)) needs \(tr.property.valueKind.rawValue) values.")
                }
                if tr.property == .opacity, let v = k.value.scalar, !(0...1).contains(v) {
                    throw PackError(.invalidValue, "\(what): opacity keyframes must be 0–1.")
                }
            }
        }
        // Bindings.
        for b in s.bindings {
            guard let p = parameters.first(where: { $0.id == b.parameter }) else {
                throw PackError(.invalidControl, "\(what): binding to undeclared parameter \(b.parameter).")
            }
            guard p.type == b.property.valueKind else {
                throw PackError(.invalidControl, "\(what): parameter \(p.id) (\(p.type.rawValue)) cannot drive \(b.property.rawValue).")
            }
            if b.property == .playbackRate {
                guard b.node == nil else { throw PackError(.invalidControl, "\(what): playback.rate bindings have no object.") }
            } else {
                guard let n = b.node, ids.contains(n) else {
                    throw PackError(.invalidControl, "\(what): binding of \(p.id) needs an existing object.")
                }
            }
        }
    }

    /// Validation inside a package: the scene's asset references must also be listed as the scene's dependencies.
    static func validate(_ s: SceneDocument, asset: AssetEntry, manifest: PackageManifest, limits: PackageLimits,
                         warnings: inout [String]) throws {
        let kinds = Dictionary(uniqueKeysWithValues: manifest.assets.map { ($0.id, $0.kind) })
        try validate(s, assetKinds: kinds, parameters: manifest.controls.parameters, limits: limits)
        for ref in s.referencedAssets where !asset.dependencies.contains(ref) {
            throw PackError(.dependency, "Scene \(s.id) uses \(ref) but does not list it in its dependencies.")
        }
        if manifest.entry == asset.id, abs(manifest.playback.duration - s.duration) > 1e-6 {
            warnings.append("playback.duration differs from the entry scene's duration; the scene's is used.")
        }
    }
}
