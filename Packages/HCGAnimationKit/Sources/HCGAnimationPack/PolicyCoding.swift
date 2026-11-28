//
//  PolicyCoding.swift
//  HCGAnimationPack — Hakmi Capital Group
//
//  Codable for the shared fallback policies, so the animation package format (HCGAnimationFormat) stores the same
//  strings as pack v1 and the iOS tweak ("still" / "play" / "system").
//

import Foundation

extension MotionPolicy: Codable {}
extension PowerPolicy: Codable {}
extension Scaling: Codable {}
