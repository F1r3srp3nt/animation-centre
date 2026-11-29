//
//  CapabilityReport.swift
//  HCGAnimationPlayer — Hakmi Capital Group
//
//  An honest report of what animation features this Mac and macOS version support, measured on the machine (not
//  assumed). Each system surface says whether it is public API, configuration-profile only, or has no public API,
//  matching docs/MACOS-SYSTEM-SURFACES.md (checked against Apple's documentation, 2026-11-28).
//

#if canImport(AppKit) && canImport(SceneKit)
import AppKit
import CoreMedia
import Foundation
import Metal
import VideoToolbox

public struct CapabilityReport: Codable, Equatable, Sendable {
    public struct Display: Codable, Equatable, Sendable {
        public var id: UInt32
        public var name: String
        public var points: String
        public var pixels: String
        public var scale: Double
        public var maxFramesPerSecond: Int
        public var maxEDR: Double
    }

    public struct Feature: Codable, Equatable, Sendable, Identifiable {
        public enum Status: String, Codable, Sendable {
            case available = "available"            // works here, implemented in Animation Center - macOS
            case availableNotUsed = "available, not used"
            case planned = "public API, not built yet"
            case profileOnly = "configuration profile (MDM) only"
            case unsupported = "no public API"
            case unavailable = "not available on this Mac"
        }
        public var id: String
        public var title: String
        public var status: Status
        public var detail: String
    }

    public var generated: String
    public var macOS: String
    public var model: String
    public var architecture: String
    public var processor: String
    public var memoryGB: Double
    public var gpu: String
    public var metal: Bool
    public var displays: [Display]
    public var hardwareDecode: [String: Bool]
    public var reduceMotion: Bool
    public var lowPowerMode: Bool
    public var thermalState: String
    public var features: [Feature]

    public static func current() -> CapabilityReport {
        let info = ProcessInfo.processInfo
        let v = info.operatingSystemVersion
        let device = MTLCreateSystemDefaultDevice()
        let screens = NSScreen.screens
        let displays = screens.map { s -> Display in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let px = CGSize(width: s.frame.width * s.backingScaleFactor, height: s.frame.height * s.backingScaleFactor)
            return Display(id: id, name: s.localizedName, points: "\(Int(s.frame.width))×\(Int(s.frame.height))",
                           pixels: "\(Int(px.width))×\(Int(px.height))", scale: Double(s.backingScaleFactor),
                           maxFramesPerSecond: s.maximumFramesPerSecond,
                           maxEDR: Double(s.maximumPotentialExtendedDynamicRangeColorComponentValue))
        }
        let codecs: [(String, CMVideoCodecType)] = [("H.264", kCMVideoCodecType_H264), ("HEVC", kCMVideoCodecType_HEVC),
                                                    ("ProRes 422", kCMVideoCodecType_AppleProRes422),
                                                    ("AV1", 0x6176_3031 /* 'av01' */)]
        var decode: [String: Bool] = [:]
        for (name, c) in codecs { decode[name] = VTIsHardwareDecodeSupported(c) }
        let thermal: String
        switch info.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        let osText = "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion) (\(info.operatingSystemVersionString))"
        var features: [Feature] = []
        func add(_ id: String, _ t: String, _ s: Feature.Status, _ d: String) {
            features.append(Feature(id: id, title: t, status: s, detail: d))
        }
        add("desktop", "Animated desktop (video and 3D)", .available,
            "Borderless windows at the desktop window level, below the icons, on every Space (public API). The system wallpaper is never changed; Stop restores the normal desktop.")
        add("displays", "Multiple displays", .available,
            "\(screens.count) display(s) connected now. One desktop window per display, or chosen displays only; hot-plug follows automatically.")
        add("scene3d", "3D scenes (SceneKit)", device == nil ? .unavailable : .available,
            device == nil ? "No Metal device." : "SceneKit on \(device!.name). Apple has soft-deprecated SceneKit (still supported); the engine is renderer-independent.")
        add("video", "Video playback (AVFoundation)", .available,
            "H.264 hardware decode: \(decode["H.264"] == true ? "yes" : "no"); HEVC: \(decode["HEVC"] == true ? "yes" : "no").")
        add("embedded", "Embedded player for HCG apps", .available, "HCGAnimationPlayer (AppKit/SwiftUI) with declarative triggers and parameters.")
        add("lockScreen", "Lock Screen video or image", .unsupported,
            "macOS has no public API for apps to draw on the Lock Screen. Animation Center does not simulate one; its desktop windows pause while the screen is locked.")
        add("loginWindowPicture", "Login window / locked wallpaper", .profileOnly,
            "Only through device management (com.apple.desktop override-picture-path). Not used.")
        add("screenSaver", "Screen saver", .planned,
            "ScreenSaver framework (.saver bundle) is public API; Apple notes its compatibility shim has open issues on macOS 26. A screen saver is not the Lock Screen.")
        add("systemWallpaper", "System wallpaper (still image)", .availableNotUsed,
            "NSWorkspace.setDesktopImageURL sets a still image per screen (public API). Not used, so Stop is always a clean restore.")
        add("reduceMotion", "Reduce Motion / Low Power / heat", .available,
            "Followed by every player with the package's policies (still frame or pause).")
        var sysctlModel = "unknown"
        var size = 0
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &buf, &size, nil, 0) == 0 { sysctlModel = String(cString: buf) }
        }
        var brand = "unknown"
        size = 0
        if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 { brand = String(cString: buf) }
        }
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let f = ISO8601DateFormatter()
        return CapabilityReport(generated: f.string(from: Date()), macOS: osText, model: sysctlModel, architecture: arch,
                                processor: brand, memoryGB: (Double(info.physicalMemory) / 1_073_741_824 * 10).rounded() / 10,
                                gpu: device?.name ?? "none", metal: device != nil, displays: displays,
                                hardwareDecode: decode,
                                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                lowPowerMode: info.isLowPowerModeEnabled, thermalState: thermal, features: features)
    }

    public func jsonData() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }
}
#endif
