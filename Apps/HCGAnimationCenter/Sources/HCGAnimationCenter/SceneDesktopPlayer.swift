//
//  SceneDesktopPlayer.swift
//  Animation Center - macOS — Hakmi Capital Group
//
//  Plays an animation package (3D scene or video) behind the desktop icons, on all displays or on chosen ones.
//  Same restore rule as the video-pack desktop player: it never changes the system wallpaper; it draws in its own
//  borderless windows at the desktop window level that ignore the mouse and join every Space, and Stop closes them.
//
//  Resource limits: scenes render at most 30 frames per second on the desktop; rendering stops while a display's
//  window is fully covered, while the Mac sleeps, the screen is locked or the screen saver runs, and follows the
//  package's Reduce Motion / Low Power policies (still frame, or hidden). Packages are validated before use.
//

import AppKit
import Combine
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGAnimationPlayer

final class SceneDesktopWindow: NSWindow {
    let player = HCGAnimationPlayerView(frame: .zero)
    let displayID: CGDirectDisplayID
    private var occlusionToken: NSObjectProtocol?
    var onOcclusionChange: ((Bool) -> Void)?

    init(target: DisplayTarget) {
        displayID = target.id
        super.init(contentRect: target.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = DesktopWindow.desktopLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        title = "Animation Center - macOS Desktop"
        player.followsSystemConditions = false // the app's monitor decides (sleep, lock, overrides)
        player.preferredFramesPerSecond = 30
        contentView = player
        setFrame(target.frame, display: false)
        occlusionToken = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onOcclusionChange?(self.occlusionState.contains(.visible))
            }
        }
    }

    deinit { if let occlusionToken { NotificationCenter.default.removeObserver(occlusionToken) } }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SceneDesktopPlayer: ObservableObject {
    enum Displays: Equatable {
        case all
        case only(Set<CGDirectDisplayID>)
    }

    @Published private(set) var applied: PackageItem?
    @Published private(set) var statusText = "Stopped — normal desktop"
    @Published private(set) var userPaused = false
    @Published var displays: Displays = .all { didSet { if displays != oldValue { syncDisplays(reason: "display choice") } } }
    @Published var scaling: Scaling? { didSet { for w in windows.values { w.player.videoScaling = scaling } } }

    let monitor: SystemMonitor
    private(set) var windows: [CGDirectDisplayID: SceneDesktopWindow] = [:]
    private var hidden: Set<CGDirectDisplayID> = []
    private var cancellables: Set<AnyCancellable> = []
    var displayProvider: () -> [DisplayTarget] = DisplayTarget.current
    /// Called after apply so the other desktop player can stop (only one owns the desktop).
    var onApply: (() -> Void)?

    init(monitor: SystemMonitor) {
        self.monitor = monitor
        monitor.$conditions.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.evaluate() } }
        }.store(in: &cancellables)
        monitor.$suspensions.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.evaluate() } }
        }.store(in: &cancellables)
        monitor.$screenConfigurationGeneration.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.syncDisplays(reason: "display configuration changed") } }
        }.store(in: &cancellables)
    }

    var isActive: Bool { applied != nil }

    func apply(_ item: PackageItem, displays d: Displays = .all) {
        onApply?()
        stopWindows()
        applied = item
        userPaused = false
        displays = d
        EventLog.shared.log("desktop (package): apply \(item.name) \(item.package.manifest.version) [\(item.package.manifest.id)]")
        syncDisplays(reason: "apply")
    }

    func pause() { guard isActive else { return }; userPaused = true; evaluate() }
    func resume() { guard isActive else { return }; userPaused = false; evaluate() }

    /// Closes every desktop window: the unchanged system wallpaper shows again.
    func stop() {
        let n = windows.count
        stopWindows()
        if applied != nil { EventLog.shared.log("desktop (package): stop, closed \(n) window(s); normal desktop restored") }
        applied = nil
        userPaused = false
        statusText = "Stopped — normal desktop"
    }

    private func stopWindows() {
        for w in windows.values {
            w.player.unload()
            w.onOcclusionChange = nil
            w.orderOut(nil)
            w.close()
        }
        windows = [:]
        hidden = []
    }

    func targets() -> [DisplayTarget] {
        let all = displayProvider()
        switch displays {
        case .all: return all
        case .only(let ids): return all.filter { ids.contains($0.id) }
        }
    }

    func syncDisplays(reason: String) {
        guard let item = applied else { return }
        let ts = targets()
        let ids = Set(ts.map(\.id))
        for (id, w) in windows where !ids.contains(id) {
            w.player.unload(); w.orderOut(nil); w.close()
            windows[id] = nil
            EventLog.shared.log("desktop (package): display \(id) removed (\(reason))")
        }
        for t in ts {
            if let w = windows[t.id] {
                if w.frame != t.frame { w.setFrame(t.frame, display: true) }
                continue
            }
            let w = SceneDesktopWindow(target: t)
            w.player.videoScaling = scaling
            w.player.hostConditions = monitor.conditions
            w.onOcclusionChange = { [weak self, weak w] visible in
                guard let self, let w else { return }
                if visible { self.hidden.remove(w.displayID) } else { self.hidden.insert(w.displayID) }
                self.evaluate()
            }
            do {
                try w.player.load(item.package)
            } catch {
                EventLog.shared.log("desktop (package): could not load on display \(t.id): \(error.localizedDescription)")
            }
            windows[t.id] = w
            w.orderFrontRegardless()
            EventLog.shared.log("desktop (package): display \(t.id) \(t.name) \(Int(t.frame.width))x\(Int(t.frame.height)) (\(reason))")
        }
        evaluate()
    }

    func evaluate() {
        guard applied != nil else { return }
        let c = monitor.conditions
        let suspension = monitor.suspensions.first
        for w in windows.values {
            w.player.hostConditions = c
            w.player.isSuspended = suspension != nil || hidden.contains(w.displayID)
            if userPaused { w.player.pause() } else if w.player.status.state != .playing { w.player.play() }
            if case .none = w.player.status.mode { w.orderOut(nil) } else { w.orderFrontRegardless() }
        }
        let st = windows.values.first?.player.status
        if let s = suspension { statusText = "Paused — \(s.rawValue)" }
        else if userPaused { statusText = "Paused from the menu bar" }
        else if let st, case .still(let r) = st.mode { statusText = "Still frame — \(r)" }
        else if let st, case .none(let r) = st.mode { statusText = r }
        else { statusText = "Playing on \(windows.count) display\(windows.count == 1 ? "" : "s")" }
    }

    var windowSummaries: [String] {
        windows.values.sorted { $0.displayID < $1.displayID }.map {
            "display \($0.displayID): \(Int($0.frame.width))x\(Int($0.frame.height)) level \($0.level.rawValue) visible \($0.isVisible) \($0.player.status.summary) frames \($0.player.renderedFrames)"
        }
    }
}
