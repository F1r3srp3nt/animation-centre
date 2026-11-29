//
//  SystemConditionsObserver.swift
//  HCGAnimationPlayer — Hakmi Capital Group
//
//  Reduce Motion, Low Power Mode and thermal state for embedded players (public APIs on macOS and iOS). Animation
//  Center - macOS has its own, fuller monitor (sleep, lock, screen saver) and passes conditions in directly.
//

#if canImport(SceneKit)
import Foundation
import HCGAnimationPack
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

@MainActor
public final class SystemConditionsObserver {
    public private(set) var conditions = SystemConditions()
    public var onChange: ((SystemConditions) -> Void)?
    /// Test hook: treat Reduce Motion as off (CI machines often have it on).
    public var ignoreReduceMotion = false { didSet { refresh() } }
    private var tokens: [NSObjectProtocol] = []

    public init() {
        let nc = NotificationCenter.default
        let onNotify: @Sendable (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        tokens.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil, using: onNotify))
        tokens.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil, using: onNotify))
        #if canImport(AppKit)
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: nil, using: onNotify))
        #else
        tokens.append(nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: nil, using: onNotify))
        #endif
        refresh()
    }

    public static var systemReduceMotion: Bool {
        #if canImport(AppKit)
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        return UIAccessibility.isReduceMotionEnabled
        #endif
    }

    public func refresh() {
        let info = ProcessInfo.processInfo
        let next = SystemConditions(reduceMotion: ignoreReduceMotion ? false : Self.systemReduceMotion,
                                    lowPower: info.isLowPowerModeEnabled,
                                    thermalPressure: info.thermalState == .serious || info.thermalState == .critical)
        guard next != conditions else { return }
        conditions = next
        onChange?(next)
    }

    func invalidate() {
        for t in tokens {
            NotificationCenter.default.removeObserver(t)
            #if canImport(AppKit)
            NSWorkspace.shared.notificationCenter.removeObserver(t)
            #endif
        }
        tokens = []
    }
}
#endif
