//
//  HCGAnimationSaverView.swift
//  HCG Animation screen saver — Hakmi Capital Group
//
//  A macOS screen saver module (ScreenSaver.framework) that plays the "screen-saver" placement of the animation pack
//  installed inside this bundle (Contents/Resources/Pack, written by HCG Animation Center). Same renderer as the
//  desktop player: trim, loop / play once, speed, fill / fit / crop, still frame; video-only composition, so it is
//  silent and never opens an audio device.
//
//  What it is for: with "Require password after screen saver begins" set to Immediately, the animation is what shows
//  while the Mac is locked by the screen saver (hot corner, idle). Dismissing it goes to macOS's own password /
//  Touch ID prompt — this module draws nothing above authentication and handles no input.
//
//  macOS 14+ runs third-party savers in the legacyScreenSaver host, which may keep instances alive after the saver
//  stops; the module therefore also releases its player on "com.apple.screensaver.willstop".
//

import AppKit
import HCGPackPlayer
import ScreenSaver

@objc(HCGAnimationSaverView)
final class HCGAnimationSaverView: ScreenSaverView {
    private var playerView: PackPlayerView?
    private var messageLabel: NSTextField?
    private var pack: AnimationPack?
    private var packFolder: URL?
    private var placement: PlacementID = .screenSaver
    private var willStopToken: NSObjectProtocol?
    private var startedAt: Date?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    deinit {
        if let willStopToken { DistributedNotificationCenter.default().removeObserver(willStopToken) }
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setUp() {
        animationTimeInterval = 1.0 // nothing is drawn per frame: AVPlayerLayer animates on its own
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        let folder = Bundle(for: HCGAnimationSaverView.self).resourceURL?.appendingPathComponent("Pack", isDirectory: true)
        do {
            guard let folder else { throw PackError(.unreadable, "no Pack folder") }
            let pack = try AnimationPack.read(contentsOf: folder)
            self.pack = pack
            self.packFolder = folder
            placement = pack.placement(.screenSaver) != nil ? .screenSaver : (pack.placement(.desktop) != nil ? .desktop : pack.defaultPlacement)
            let view = PackPlayerView(frame: bounds)
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            playerView = view
            view.display = .still // until startAnimation: no decoder is created before the saver runs
            view.load(pack: pack, folder: folder, placement: placement)
            view.onStateChange = { [weak self] state in self?.log("state: \(state.label)") }
            log("loaded \(pack.name) [\(pack.id)] placement \(placement.rawValue) preview \(isPreview)")
        } catch {
            showMessage("HCG Animation\nOpen HCG Animation Center and choose “Install Screen Saver”.")
            log("no pack: \(error.localizedDescription)")
        }
        willStopToken = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screensaver.willstop"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.log("willstop: releasing the player")
                self?.playerView?.releasePlayer(keepState: false)
            }
        }
    }

    private func showMessage(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.textColor = NSColor(white: 0.85, alpha: 1)
        label.font = .systemFont(ofSize: isPreview ? 11 : 22, weight: .medium)
        label.frame = bounds.insetBy(dx: bounds.width * 0.1, dy: bounds.height * 0.4)
        label.autoresizingMask = [.width, .height]
        addSubview(label)
        messageLabel = label
    }

    /// Thumbnails in System Settings show the still (no decoder for a tiny preview); the running saver follows the
    /// placement's Reduce Motion / Low Power choices.
    private var mode: PlayerDisplay {
        guard let pack, let p = pack.placement(placement) else { return .still }
        if isPreview { return .still }
        let conditions = SystemConditions(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                          lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                          thermalPressure: [.serious, .critical].contains(ProcessInfo.processInfo.thermalState))
        switch RenderPolicy.mode(for: p, conditions: conditions) {
        case .play: return .playing
        case .still(let reason):
            playerView?.stillReason = reason
            return .still
        case .none:
            playerView?.stillReason = "Low Power Mode"
            return .still // a screen saver has nothing behind it: show the still rather than black
        }
    }

    override func startAnimation() {
        super.startAnimation()
        startedAt = Date()
        if let pack, let packFolder, playerView?.preset == nil {
            playerView?.load(pack: pack, folder: packFolder, placement: placement)
        }
        playerView?.display = mode
        log("startAnimation → \(mode.rawValue)")
    }

    override func stopAnimation() {
        super.stopAnimation()
        playerView?.releasePlayer(keepState: false)
        log("stopAnimation: player released after \(Int(Date().timeIntervalSince(startedAt ?? Date()))) s")
    }

    override func animateOneFrame() {}

    // MARK: Diagnostics (read by HCG Animation Center's tests through KVC; also logged)

    @objc class var hcgLivePlayerCount: Int { PackPlayerView.livePlayerCount }

    @objc var hcgDiagnostics: [String: Any] {
        [
            "pack": pack?.name ?? "",
            "placement": placement.rawValue,
            "state": playerView?.state.label ?? "no player",
            "time": playerView?.currentTime ?? -1,
            "audioTracks": playerView?.playingAudioTrackCount ?? -1,
            "videoOnScreen": playerView?.isVideoOnScreen ?? false,
            "still": playerView?.hasStillImage ?? false,
            "livePlayers": PackPlayerView.livePlayerCount,
            "livePlayerDetails": PackPlayerView.livePlayerDetails.joined(separator: " | "),
        ]
    }

    /// $TMPDIR/hcg-animation-saver.log — inside legacyScreenSaver's container when run by macOS.
    private func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  [\(ProcessInfo.processInfo.processName) \(ProcessInfo.processInfo.processIdentifier)] \(message)\n"
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hcg-animation-saver.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
