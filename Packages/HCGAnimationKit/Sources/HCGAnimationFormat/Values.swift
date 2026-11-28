//
//  Values.swift
//  HCGAnimationFormat — Hakmi Capital Group
//
//  Plain value types of the animation package format. Foundation only (builds and tests on Linux). Vectors are JSON
//  arrays `[x, y, z]`, colours are `"#RRGGBB"` or `"#RRGGBBAA"`, so a document stays readable and diffable.
//

import Foundation

/// A 3-component vector (metres for positions, degrees for Euler rotations, factors for scale).
public struct Vec3: Equatable, Hashable, Sendable, Codable {
    public var x: Double, y: Double, z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }

    public static let zero = Vec3(0, 0, 0)
    public static let one = Vec3(1, 1, 1)

    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var components: [Double] { [x, y, z] }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        guard c.count == 3 else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "a vector has exactly three numbers")
        }
        x = try c.decode(Double.self); y = try c.decode(Double.self); z = try c.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x); try c.encode(y); try c.encode(z)
    }

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
}

/// An sRGB colour with alpha, components 0…1, quantized to 8 bits per channel (what the file stores), so a value
/// survives save → reopen exactly.
public struct RGBAColor: Equatable, Hashable, Sendable, Codable, CustomStringConvertible {
    public var r: Double, g: Double, b: Double, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = Self.clamp(r); self.g = Self.clamp(g); self.b = Self.clamp(b); self.a = Self.clamp(a)
    }

    /// `#RRGGBB` or `#RRGGBBAA` (case-insensitive). Anything else is nil.
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6 || s.count == 8, s.allSatisfy({ $0.isHexDigit }), let v = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 {
            self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
        } else {
            self.init(r: Double((v >> 24) & 0xFF) / 255, g: Double((v >> 16) & 0xFF) / 255,
                      b: Double((v >> 8) & 0xFF) / 255, a: Double(v & 0xFF) / 255)
        }
    }

    public var hex: String {
        func byte(_ v: Double) -> String {
            let s = String(Int((Self.clamp(v) * 255).rounded()), radix: 16, uppercase: true)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + byte(r) + byte(g) + byte(b) + (a < 1 ? byte(a) : "")
    }

    public var description: String { hex }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = RGBAColor(hex: s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "colours are #RRGGBB or #RRGGBBAA, not \(s)")
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }

    static func clamp(_ v: Double) -> Double { v.isFinite ? (min(max(v, 0), 1) * 255).rounded() / 255 : 0 }

    public static let white = RGBAColor(r: 1, g: 1, b: 1)
    public static let black = RGBAColor(r: 0, g: 0, b: 0)
}

/// A value a keyframe or a parameter carries. JSON: a number, a boolean, `[x, y, z]` or a colour string.
public enum AnimValue: Equatable, Hashable, Sendable, Codable {
    case scalar(Double)
    case vector(Vec3)
    case color(RGBAColor)
    case bool(Bool)

    public enum Kind: String, Sendable, Codable { case scalar, vector, color, bool }

    public var kind: Kind {
        switch self {
        case .scalar: return .scalar
        case .vector: return .vector
        case .color: return .color
        case .bool: return .bool
        }
    }

    public var scalar: Double? { if case .scalar(let v) = self { return v } else { return nil } }
    public var vector: Vec3? { if case .vector(let v) = self { return v } else { return nil } }
    public var color: RGBAColor? { if case .color(let v) = self { return v } else { return nil } }
    public var bool: Bool? { if case .bool(let v) = self { return v } else { return nil } }

    public var isFinite: Bool {
        switch self {
        case .scalar(let v): return v.isFinite
        case .vector(let v): return v.isFinite
        case .color, .bool: return true
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Bool first: Foundation never decodes a Bool from 0/1, and never a Double from true/false.
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let d = try? c.decode(Double.self) { self = .scalar(d); return }
        if let s = try? c.decode(String.self) {
            guard let col = RGBAColor(hex: s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "unknown value \(s)")
            }
            self = .color(col); return
        }
        if let v = try? c.decode(Vec3.self) { self = .vector(v); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "a value is a number, boolean, [x,y,z] or #colour")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .scalar(let v): try c.encode(v)
        case .vector(let v): try c.encode(v)
        case .color(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        }
    }
}
