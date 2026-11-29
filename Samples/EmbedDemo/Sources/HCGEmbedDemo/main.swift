//
//  HCG Embed Demo — Hakmi Capital Group
//
//  A host app embedding an animation package. The integration is these lines:
//
//      let player = HCGAnimationPlayerView(frame: …)
//      player.autoplay = false                      // the host decides when it starts
//      try player.load(packageAt: packageURL)       // validated: paths, sizes, formats, every SHA-256
//      launchButton → player.trigger("app.play")    // the package's own declarative trigger: seek 0, play
//
//  Options:  --package PATH.hcganim   use another package (default: the bundled HCGOrbit.hcganim)
//            --self-check [--report FILE] [--ignore-reduce-motion]   click through the app and write a report
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGAnimationPlayer

@MainActor
final class DemoController: NSObject {
    let window: NSWindow
    let player = HCGAnimationPlayerView(frame: .zero)
    let launchButton = NSButton(title: "Launch Animation", target: nil, action: nil)
    let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    let resumeButton = NSButton(title: "Resume", target: nil, action: nil)
    let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    let accentButton = NSButton(title: "Change Accent", target: nil, action: nil)
    let statusLabel = NSTextField(labelWithString: "")
    var packageURL: URL?
    var loadError: String?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "HCG Embed Demo"
        window.center()
        let content = NSView()
        window.contentView = content
        player.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(player)
        let bar = NSStackView(views: [launchButton, pauseButton, resumeButton, stopButton, accentButton, statusLabel])
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            player.topAnchor.constraint(equalTo: content.topAnchor),
            player.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            player.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            player.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        launchButton.keyEquivalent = "\r"
        for (b, sel) in [(launchButton, #selector(launch)), (pauseButton, #selector(pause)), (resumeButton, #selector(resume)),
                         (stopButton, #selector(stop)), (accentButton, #selector(accent))] {
            b.target = self
            b.action = sel
            b.bezelStyle = .rounded
        }
        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        player.onStatusChange = { [weak self] s in self?.statusLabel.stringValue = s.summary }
    }

    func load(_ url: URL) {
        packageURL = url
        player.autoplay = false
        do {
            try player.load(packageAt: url)
            statusLabel.stringValue = player.status.summary
        } catch {
            loadError = error.localizedDescription
            statusLabel.stringValue = "Could not load: \(error.localizedDescription)"
        }
    }

    @objc func launch() { player.trigger("app.play") }
    @objc func pause() { player.trigger("app.pause") }
    @objc func resume() { player.trigger("app.resume") }
    @objc func stop() { player.trigger("app.stop") }
    @objc func accent() {
        let colours = ["#FF6B6B", "#2EC4B6", "#E8B23A", "#9B5DE5"]
        try? player.setParameter("accent", .color(RGBAColor(hex: colours.randomElement()!)!))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: DemoController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let args = CommandLine.arguments
            let c = DemoController()
            controller = c
            let url: URL
            if let i = args.firstIndex(of: "--package"), i + 1 < args.count {
                url = URL(fileURLWithPath: args[i + 1])
            } else {
                let name = Bundle.main.object(forInfoDictionaryKey: "HCGAnimationPackage") as? String ?? "HCGOrbit.hcganim"
                url = Bundle.main.resourceURL!.appendingPathComponent(name)
            }
            if args.contains("--ignore-reduce-motion") { c.player.ignoreReduceMotion = true }
            c.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            c.load(url)
            if args.contains("--self-check") {
                Task { @MainActor in
                    let ok = await SelfCheck.run(c, args: args)
                    exit(ok ? 0 : 1)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
enum SelfCheck {
    static func run(_ c: DemoController, args: [String]) async -> Bool {
        let reportURL = args.firstIndex(of: "--report").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hcg-embed-demo.txt")
        var lines: [String] = []
        var ok = true
        func line(_ s: String) { lines.append(s); print(s) }
        func expect(_ cond: Bool, _ s: String) { if !cond { ok = false }; line("\(cond ? "PASS" : "FAIL") \(s)") }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        let p = c.player
        await wait(1.0)

        line("package=\(c.packageURL?.path ?? "-")")
        expect(c.loadError == nil && p.package != nil, "package loaded and validated (\(p.package?.manifest.name ?? c.loadError ?? "-") \(p.package?.manifest.version ?? ""))")
        line("reduceMotion.system=\(SystemConditionsObserver.systemReduceMotion) ignored=\(p.ignoreReduceMotion)")
        line("hostEvents=\(p.package?.manifest.controls.hostEvents.joined(separator: ",") ?? "")")

        let f0 = p.renderedFrames
        await wait(0.8)
        expect(p.status.state == .stopped, "waits for the host: \(p.status.summary)")
        expect(p.renderedFrames - f0 <= 2, "no continuous rendering before the button (frames \(f0) → \(p.renderedFrames))")
        let still = p.snapshot()

        c.launchButton.performClick(nil)
        line("click=\(c.launchButton.title)")
        await wait(0.3)
        let a = p.snapshot()
        let fa = p.renderedFrames
        await wait(1.2)
        let b = p.snapshot()
        let st = p.status
        expect(st.state == .playing, "button started playback: \(st.summary)")
        expect(st.time > 0.8, String(format: "time advanced to %.2f s", st.time))
        expect(p.renderedFrames - fa > 20, "rendering while playing (\(p.renderedFrames - fa) frames in 1.2 s)")
        let moved = diff(a, b)
        expect(moved > 0.003, String(format: "the picture moves while playing (%.2f%% of pixels changed)", moved * 100))
        line(String(format: "stillVsPlaying=%.4f", diff(still, b)))
        save(b, reportURL.deletingLastPathComponent().appendingPathComponent("embed-demo-playing.png"))

        c.pauseButton.performClick(nil)
        await wait(0.3)
        let fp = p.renderedFrames, tp = p.status.time
        await wait(0.8)
        expect(p.status.state == .paused && p.renderedFrames - fp <= 2 && p.status.time == tp,
               "Pause stops time and rendering (\(p.status.summary), frames +\(p.renderedFrames - fp))")
        c.resumeButton.performClick(nil)
        await wait(0.5)
        expect(p.status.state == .playing && p.status.time > tp, "Resume continues: \(p.status.summary)")

        c.accentButton.performClick(nil)
        let bad = (try? p.setParameter("no-such-parameter", .scalar(1))) == nil
        let wrongType = (try? p.setParameter("accent", .scalar(1))) == nil
        expect(bad && wrongType, "undeclared parameters and wrong value types are refused")
        expect(p.trigger("timeline.ended") == 0 && p.trigger("app.nonexistent") == 0, "hosts cannot fake engine events; unknown events do nothing")

        p.followsSystemConditions = false
        p.hostConditions = SystemConditions(reduceMotion: true)
        await wait(0.4)
        let fr = p.renderedFrames
        await wait(0.6)
        expect(!p.status.mode.isPlaying && p.renderedFrames - fr <= 2, "Reduce Motion shows the still frame and stops rendering (\(p.status.summary))")
        p.hostConditions = SystemConditions()
        p.followsSystemConditions = true

        c.stopButton.performClick(nil)
        await wait(0.3)
        expect(p.status.state == .stopped && p.status.time == 0, "Stop rewinds: \(p.status.summary)")
        line("events=\(p.eventLog.joined(separator: " | "))")
        line("result=\(ok ? "ok" : "failed")")
        line("done=1")
        try? (lines.joined(separator: "\n") + "\n").write(to: reportURL, atomically: true, encoding: .utf8)
        return ok
    }

    static func diff(_ a: CGImage?, _ b: CGImage?) -> Double {
        guard let a, let b else { return 0 }
        func px(_ i: CGImage) -> [UInt8] {
            var d = [UInt8](repeating: 0, count: a.width * a.height * 4)
            let ctx = CGContext(data: &d, width: a.width, height: a.height, bitsPerComponent: 8, bytesPerRow: a.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(i, in: CGRect(x: 0, y: 0, width: a.width, height: a.height))
            return d
        }
        let x = px(a), y = px(b)
        var changed = 0, total = 0, i = 0
        while i + 2 < x.count {
            if abs(Int(x[i]) - Int(y[i])) + abs(Int(x[i + 1]) - Int(y[i + 1])) + abs(Int(x[i + 2]) - Int(y[i + 2])) > 24 { changed += 1 }
            total += 1
            i += 16
        }
        return total == 0 ? 0 : Double(changed) / Double(total)
    }

    static func save(_ img: CGImage?, _ url: URL) {
        guard let img, let d = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return }
        try? d.write(to: url)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
