//
//  PackError.swift
//  HCGAnimationPack — Hakmi Capital Group
//
//  Codes 1–7 are HCGBackgroundKit's HCGBackgroundError values, so an error means the same thing on iOS and macOS.
//

import Foundation

public struct PackError: Error, Equatable, LocalizedError, CustomStringConvertible {
    public enum Code: Int, Sendable {
        case notAPreset = 1         // wrong "format", not a JSON object
        case unsupportedVersion = 2 // formatVersion newer than this reader (never guessed at)
        case missingValue = 3
        case invalidValue = 4
        case unsafeFileName = 5
        case unreadable = 6
        case mediaUnplayable = 7
        // Pack / catalog additions
        case checksumMismatch = 20
        case sizeMismatch = 21
        case insecureURL = 22
        case network = 23
        // Animation package v1 additions (HCGAnimationFormat)
        case unsupportedMediaType = 30 // file content or extension not on the allowlist
        case limitExceeded = 31        // a size, count or duration limit
        case dependency = 32           // missing, wrong-kind or circular asset dependency
        case undeclaredFile = 33       // a file in the package folder that the manifest does not list
        case invalidControl = 34       // a command, trigger or parameter that the package does not declare
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }
    public var description: String { "[\(code.rawValue)] \(message)" }
}
