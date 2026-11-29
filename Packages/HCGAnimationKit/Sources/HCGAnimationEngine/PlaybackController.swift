//
//  PlaybackController.swift
//  HCGAnimationEngine — Hakmi Capital Group
//
//  The player state machine shared by every surface: Animation Studio's preview, Animation Center's preview and
//  desktop, and HCGAnimationPlayer inside other HCG apps. It accepts only the declarative commands of the format
//  (play, pause, stop, seek, setLoop, setRate, setParameter), runs the package's triggers for engine and host
//  events, and applies the fallback policy (Reduce Motion, Low Power, heat) through RenderPolicy — the same rules as
//  pack v1 and the iOS project. Not thread-safe: adapters call it from one thread or behind a lock.
//

import Foundation
import HCGAnimationFormat
import HCGAnimationPack

public enum PlaybackState: String, Sendable, Equatable {
    case stopped, playing, paused, finished
}

public struct PlayerStatus: Equatable, Sendable {
    public var state: PlaybackState
    public var time: Double
    public var duration: Double
    public var loop: Bool
    public var rate: Double
    public var mode: RenderMode

    public init(state: PlaybackState, time: Double, duration: Double, loop: Bool, rate: Double, mode: RenderMode) {
        self.state = state; self.time = time; self.duration = duration; self.loop = loop; self.rate = rate; self.mode = mode
    }

    /// One line for logs and self-checks, e.g. "playing 1.25/4.00 s (loop) — play".
    public var summary: String {
        let m: String
        switch mode {
        case .play: m = "play"
        case .still(let r): m = "still: \(r)"
        case .none(let r): m = "hidden: \(r)"
        }
        return "\(state.rawValue) \(String(format: "%.2f", time))/\(String(format: "%.2f", duration)) s\(loop ? " (loop)" : "") — \(m)"
    }
}

public struct ControlError: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String
    public init(message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

public final class PlaybackController {
    public let duration: Double
    public let playback: PlaybackSpec
    public let controls: ControlsSpec
    public private(set) var state: PlaybackState = .stopped
    public private(set) var time: Double = 0
    public private(set) var loop: Bool
    public private(set) var rate: Double
    public private(set) var parameters: [String: AnimValue]
    /// System conditions (set by the platform adapter).
    public var conditions = SystemConditions() { didSet { if oldValue != conditions { notify() } } }
    /// Called after every change of state, time jump or parameter (not on every frame advance).
    public var onChange: ((PlayerStatus) -> Void)?
    /// Events emitted by the engine and handled triggers, for logs and tests.
    public private(set) var eventLog: [String] = []
    /// Extra multiplier from `playback.rate` bindings, supplied by the evaluator.
    public var rateMultiplier: Double = 1

    public init(duration: Double, playback: PlaybackSpec, controls: ControlsSpec) {
        self.duration = max(duration, 0.001)
        self.playback = playback
        self.controls = controls
        self.loop = playback.loop
        self.rate = playback.rate
        var p: [String: AnimValue] = [:]
        for spec in controls.parameters { p[spec.id] = spec.defaultValue }
        self.parameters = p
    }

    public convenience init(package: AnimationPackage) {
        let d = package.entryScene?.duration ?? package.manifest.playback.duration
        self.init(duration: d, playback: package.manifest.playback, controls: package.manifest.controls)
    }

    public var mode: RenderMode {
        RenderPolicy.mode(reduceMotionPolicy: playback.reduceMotion, lowPowerPolicy: playback.lowPower, conditions: conditions)
    }

    /// The time to draw: the still time when the fallback policy says "still".
    public var displayTime: Double {
        if case .still = mode { return playback.stillTime }
        return time
    }

    public var status: PlayerStatus {
        PlayerStatus(state: state, time: time, duration: duration, loop: loop, rate: rate, mode: mode)
    }

    // MARK: Commands

    /// Applies a command after checking it against the package's declarations.
    public func apply(_ command: ControlCommand) throws {
        do {
            try PackageReader.validate(command, controls: controls, duration: duration, context: "Command \(command.name)")
        } catch let e as PackError {
            throw ControlError(message: e.message)
        }
        switch command {
        case .play:
            if state == .finished || (state == .stopped && time >= duration) { time = 0 }
            state = .playing
        case .pause:
            if state == .playing { state = .paused }
        case .stop:
            state = .stopped
            time = 0
        case .seek(let t):
            time = min(max(t, 0), duration)
            if state == .finished { state = .paused }
        case .setLoop(let l):
            loop = l
        case .setRate(let r):
            rate = r
        case .setParameter(let id, let v):
            if let spec = controls.parameter(id), let accepted = spec.accept(v) { parameters[id] = accepted }
        }
        notify()
    }

    /// Runs the triggers for an event (`app.play`, `host.launch`, `package.loaded`, `timeline.ended` …).
    /// Returns how many triggers matched. Unknown events are ignored (and logged).
    @discardableResult
    public func handle(event: String) -> Int {
        let matching = controls.triggers.filter { $0.event == event }
        eventLog.append(matching.isEmpty ? "\(event) (no trigger)" : "\(event) → \(matching.map(\.id).joined(separator: ","))")
        for t in matching {
            for a in t.actions { try? apply(a) }
        }
        return matching.count
    }

    /// Called once when a player has loaded the package: runs `package.loaded` triggers, then autoplay.
    public func start(autoplay: Bool? = nil) {
        handle(event: "package.loaded")
        if autoplay ?? playback.autoplay, state == .stopped { try? apply(.play) }
    }

    // MARK: Clock

    /// Advances the clock by `dt` seconds of wall time. Emits `timeline.looped` / `timeline.ended` and runs their
    /// triggers. Does nothing unless playing and the fallback policy says "play".
    public func advance(by dt: Double) {
        guard state == .playing, mode.isPlaying, dt > 0, dt.isFinite else { return }
        // Long gaps (sleep, debugger) never fast-forward more than one loop.
        let step = min(dt, duration) * rate * max(rateMultiplier, 0)
        var t = time + step
        if t >= duration {
            if loop {
                t = t.truncatingRemainder(dividingBy: duration)
                time = t
                handle(event: "timeline.looped")
            } else {
                time = duration
                state = .finished
                handle(event: "timeline.ended")
                notify()
            }
            return
        }
        time = t
    }

    private func notify() { onChange?(status) }
}
