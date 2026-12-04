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

func diag() -> [String: Any] { (view.value(forKey: "hcgDiagnostics") as? [String: Any]) ?? [:] }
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
    view.stopAnimation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        let after = diag()
        print("after stopAnimation: livePlayers=\(after["livePlayers"] ?? "?") state=\(after["state"] ?? "?")")
        let released = (after["livePlayers"] as? Int) == 0
        print(playing && released ? "PASS saver plays (time \(String(format: "%.2f→%.2f", t0, t1)), 0 audio tracks) and releases its player" : "FAIL saver playing=\(playing) released=\(released)")
        exit(playing && released ? 0 : 1)
    }
}
app.run()
