// CI host for the screen saver module: loads a .saver like macOS does (NSBundle → NSPrincipalClass → ScreenSaverView),
// runs it full-window for a few seconds, prints its diagnostics, stops it and checks the player was released.
//   swiftc -O scripts/ci/saver-host.swift -o saver-host && ./saver-host "HCG Animation.saver" [seconds]
import AppKit
import ScreenSaver

let args = CommandLine.arguments
guard args.count >= 2, let bundle = Bundle(url: URL(fileURLWithPath: args[1])) else { print("usage: saver-host <bundle> [seconds]"); exit(2) }
let seconds = args.count > 2 ? Double(args[2]) ?? 6 : 6
guard bundle.load() else { print("FAIL could not load \(args[1])"); exit(1) }
guard let cls = bundle.principalClass as? ScreenSaverView.Type else { print("FAIL principal class is not a ScreenSaverView"); exit(1) }
print("loaded \(bundle.bundleIdentifier ?? "?") principal \(NSStringFromClass(cls)) executable \(bundle.executableURL?.lastPathComponent ?? "?")")

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let frame = NSScreen.main!.frame
let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.level = .screenSaver
guard let view = cls.init(frame: NSRect(origin: .zero, size: frame.size), isPreview: false) else { print("FAIL init returned nil"); exit(1) }
window.contentView = view
window.orderFrontRegardless()
view.startAnimation()

func diag() -> [String: Any] { autoreleasepool { (view.value(forKey: "hcgDiagnostics") as? [String: Any]) ?? [:] } }
var t0 = -1.0
DispatchQueue.main.asyncAfter(deadline: .now() + 2) { t0 = diag()["time"] as? Double ?? -1 }
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
    let d = diag()
    let t1 = d["time"] as? Double ?? -1
    print("running: \(d.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))")
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "-m", args.count > 3 ? args[3] : "/tmp/saver-host.png"]
    try? shot.run(); shot.waitUntilExit()
    let playing = (d["state"] as? String) == "Playing" && t1 > t0 + 1 && (d["audioTracks"] as? Int) == 0
    let peak = d["livePlayers"] as? Int ?? -1
    view.stopAnimation()
    // AVFoundation frees a released player asynchronously: allow up to 5 s.
    var waited = 0.0
    func check() {
        let after = diag()
        let released = (after["livePlayers"] as? Int) == 0
        if !released && waited < 5 { waited += 0.25; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: check); return }
        print("live players while running: \(peak); after stopAnimation (\(waited) s): \(after["livePlayers"] ?? "?") [\(after["livePlayerDetails"] ?? "")], state=\(after["state"] ?? "?")")
        if !released {
            // Diagnostic phase: does tearing the view down free it (held by the visible view) or not (a leak)?
            window.contentView = nil
            window.orderOut(nil)
            let cls2 = bundle.principalClass as? NSObject.Type
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                print("after removing the saver view: live players \((cls2?.value(forKey: "hcgLivePlayerCount") as? Int) ?? -1)")
                // One ordinary event: AppKit drains the main thread's outer autorelease pool after handling it.
                if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                    NSApp.postEvent(e, atStart: false)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    print("after one event (outer autorelease pool drained): live players \((cls2?.value(forKey: "hcgLivePlayerCount") as? Int) ?? -1)")
                }
            }
        }
        let ok = playing && released && peak == 1
        print(ok ? "PASS saver plays (time \(String(format: "%.2f→%.2f", t0, t1)), 0 audio tracks, 1 player) and releases its player" : "FAIL saver playing=\(playing) released=\(released) players while running=\(peak)")
        DispatchQueue.main.asyncAfter(deadline: .now() + (released ? 0 : 3.5)) { exit(ok ? 0 : 1) }
    }
    check()
}
app.run()
