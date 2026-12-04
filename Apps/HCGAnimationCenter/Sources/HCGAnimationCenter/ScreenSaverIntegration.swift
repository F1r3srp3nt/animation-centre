//
//  ScreenSaverIntegration.swift
//  HCG Animation Center for Mac — Hakmi Capital Group
//
//  The supported way to show an animation while the Mac is locked: a screen saver module.
//   - Install: a copy of the bundled "HCG Animation.saver" with the chosen pack inside (Contents/Resources/Pack),
//     signed ad hoc on this Mac, placed in ~/Library/Screen Savers. The saver never reads the app's library, so it
//     works inside macOS's sandboxed screen-saver host.
//   - Select: done by you in System Settings › Screen Saver (macOS offers no public API to select a saver).
//   - Lock: System Settings › Lock Screen › "Require password after screen saver begins…" = Immediately. Then the
//     animation is what shows while locked by the screen saver; macOS's own password / Touch ID prompt dismisses it.
//   - Remove: moves the module to the Trash.
//
//  Also: an opt-in still-frame fallback for the surfaces that cannot animate (the Lock Screen itself, the login
//  window): the poster becomes the system wallpaper, and the previous wallpaper is recorded and restored.
//

import AppKit
import Foundation
import HCGAnimationPack

@MainActor
final class ScreenSaverIntegration: ObservableObject {
    static let bundleName = "HCG Animation.saver"

    struct Installed: Equatable {
        var packID: String
        var packName: String
        var installed: Date?
        var version: String
        var commit: String
    }

    enum Selection: Equatable {
        case selected
        case notSelected
        case unknown
    }

    @Published private(set) var installed: Installed?
    @Published private(set) var selection: Selection = .unknown
    @Published private(set) var busy = false
    @Published var lastMessage: Banner?

    let paths: AppPaths
    /// Self-tests install into a temporary folder instead of ~/Library/Screen Savers.
    var installDirectory: URL

    init(paths: AppPaths) {
        self.paths = paths
        installDirectory = AppSettings.isSelfTest
            ? paths.root.appendingPathComponent("Screen Savers", isDirectory: true)
            : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Screen Savers", isDirectory: true)
        refresh()
    }

    var installURL: URL { installDirectory.appendingPathComponent(Self.bundleName, isDirectory: true) }

    /// The template module shipped inside the app (Contents/Resources/ScreenSaver), or a development build.
    var templateURL: URL? {
        let fm = FileManager.default
        if let r = Bundle.main.resourceURL?.appendingPathComponent("ScreenSaver/\(Self.bundleName)"), fm.fileExists(atPath: r.path) { return r }
        if let repo = BundledResources.samplesFolder?.deletingLastPathComponent() {
            let r = repo.appendingPathComponent("build/\(Self.bundleName)")
            if fm.fileExists(atPath: r.path) { return r }
        }
        return nil
    }

    func refresh() {
        let packJSON = installURL.appendingPathComponent("Contents/Resources/Pack/pack.json")
        if let pack = try? AnimationPack.read(contentsOf: packJSON) {
            let info = NSDictionary(contentsOf: installURL.appendingPathComponent("Contents/Info.plist"))
            let date = (try? FileManager.default.attributesOfItem(atPath: packJSON.path)[.modificationDate]) as? Date
            installed = Installed(packID: pack.id, packName: pack.name, installed: date,
                                  version: info?["CFBundleShortVersionString"] as? String ?? "?",
                                  commit: info?["HCGGitCommit"] as? String ?? "?")
        } else {
            installed = nil
        }
        selection = detectSelection()
    }

    /// Best effort: macOS keeps the screen-saver choice in undocumented places, so this can only say "selected"
    /// when the module's path appears there; otherwise it says it cannot tell.
    private func detectSelection() -> Selection {
        guard installed != nil else { return .notSelected }
        let name = Self.bundleName
        if let dict = CFPreferencesCopyValue("moduleDict" as CFString, "com.apple.screensaver" as CFString,
                                             kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? [String: Any],
           let path = dict["path"] as? String, path.hasSuffix(name) {
            return .selected
        }
        let store = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        if let data = try? Data(contentsOf: store), data.range(of: Data(name.utf8)) != nil { return .selected }
        return .unknown
    }

    // MARK: Install / remove

    func install(_ item: LibraryItem) async {
        guard let template = templateURL else {
            lastMessage = Banner(text: "The screen saver module is missing from this build of the app.", isError: true)
            return
        }
        busy = true
        defer { busy = false }
        let fm = FileManager.default
        let staging = paths.root.appendingPathComponent("SaverStaging-\(UUID().uuidString)", isDirectory: true)
        do {
            try item.pack.verify(in: item.folder)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }
            let bundle = staging.appendingPathComponent(Self.bundleName, isDirectory: true)
            try fm.copyItem(at: template, to: bundle)
            let packDir = bundle.appendingPathComponent("Contents/Resources/Pack", isDirectory: true)
            try? fm.removeItem(at: packDir)
            try fm.createDirectory(at: packDir, withIntermediateDirectories: true)
            for f in item.pack.allFiles {
                try fm.copyItem(at: item.folder.appendingPathComponent(f.file), to: packDir.appendingPathComponent(f.file))
            }
            try item.pack.writeManifest(to: packDir)
            try AnimationPack.read(contentsOf: packDir).verify(in: packDir)
            try await Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", bundle.path])
            try await Self.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", bundle.path])
            try fm.createDirectory(at: installDirectory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: installURL.path) { try fm.trashItem(at: installURL, resultingItemURL: nil) }
            try fm.moveItem(at: bundle, to: installURL)
            EventLog.shared.log("screen saver: installed \(item.pack.name) [\(item.pack.id)] at \(installURL.path)")
            refresh()
            lastMessage = Banner(text: "Screen saver installed with \(item.pack.name). Select “HCG Animation” in System Settings › Screen Saver. If an older version was running, it updates the next time the screen saver starts.", isError: false)
        } catch {
            EventLog.shared.log("screen saver: install failed: \(error.localizedDescription)")
            lastMessage = Banner(text: "Could not install the screen saver: \(error.localizedDescription)", isError: true)
        }
    }

    func remove() {
        guard FileManager.default.fileExists(atPath: installURL.path) else { refresh(); return }
        do {
            try FileManager.default.trashItem(at: installURL, resultingItemURL: nil)
            EventLog.shared.log("screen saver: removed (moved to the Trash)")
            refresh()
            lastMessage = Banner(text: "Screen saver removed (moved to the Trash). Choose another screen saver in System Settings › Screen Saver.", isError: false)
        } catch {
            lastMessage = Banner(text: "Could not remove the screen saver: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: System Settings and the screen saver itself (no private API)

    static let screenSaverSettings = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension")!
    static let lockScreenSettings = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!
    static let hotCornerSettings = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!
    static let wallpaperSettings = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!

    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    /// Starts the screen saver now (the system's ScreenSaverEngine; with "require password immediately" this locks).
    func startNow() {
        let engine = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: engine, configuration: NSWorkspace.OpenConfiguration())
        EventLog.shared.log("screen saver: started from the app")
    }

    nonisolated static func run(_ tool: String, _ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            let pipe = Pipe()
            p.standardError = pipe
            p.standardOutput = pipe
            p.terminationHandler = { proc in
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if proc.terminationStatus == 0 { cont.resume() } else {
                    cont.resume(throwing: MediaImporter.ImportError(message: "\((tool as NSString).lastPathComponent) failed: \(out.trimmingCharacters(in: .whitespacesAndNewlines))"))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}

// MARK: - Still-frame fallback for the Lock Screen and login window

/// Opt-in: sets the pack's poster as the system wallpaper on every display (the Lock Screen and the login window show
/// the system wallpaper), after recording the current wallpaper of each display so it can be restored exactly.
@MainActor
final class LockScreenStill: ObservableObject {
    struct Saved: Codable, Equatable {
        var displayID: UInt32
        var displayName: String
        var url: String
        var scaling: Int?
        var allowClipping: Bool?
    }

    struct Record: Codable, Equatable {
        var packID: String
        var packName: String
        var still: String
        var saved: [Saved]
        var applied: Date
    }

    @Published private(set) var record: Record?
    let paths: AppPaths
    var recordURL: URL { paths.root.appendingPathComponent("lock-screen-still.json") }
    var stillFolder: URL { paths.root.appendingPathComponent("LockScreenStill", isDirectory: true) }

    init(paths: AppPaths) {
        self.paths = paths
        if let data = try? Data(contentsOf: recordURL) { record = try? JSONDecoder().decode(Record.self, from: data) }
    }

    var isActive: Bool { record != nil }

    func enable(_ item: LibraryItem) throws {
        let placement = item.pack.placement(.screenSaver) ?? item.pack.placement(.desktop)
        guard let stillName = placement?.preset.stillFile ?? item.pack.files.first(where: { $0.role == "poster" })?.file else {
            throw MediaImporter.ImportError(message: "\(item.pack.name) has no still frame.")
        }
        try FileManager.default.createDirectory(at: stillFolder, withIntermediateDirectories: true)
        // A new file name each time: macOS caches wallpapers by path.
        let still = stillFolder.appendingPathComponent("\(item.pack.id)-\(Int(Date().timeIntervalSince1970)).jpg")
        try FileManager.default.copyItem(at: item.folder.appendingPathComponent(stillName), to: still)
        let ws = NSWorkspace.shared
        // Keep the wallpaper the user had before the FIRST enable (not our own still).
        let saved = record?.saved ?? NSScreen.screens.compactMap { s -> Saved? in
            guard let url = ws.desktopImageURL(for: s) else { return nil }
            let o = ws.desktopImageOptions(for: s) ?? [:]
            return Saved(displayID: s.displayID, displayName: s.localizedName, url: url.path,
                         scaling: o[.imageScaling] as? Int, allowClipping: o[.allowClipping] as? Bool)
        }
        for s in NSScreen.screens {
            try ws.setDesktopImageURL(still, for: s, options: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                                                               .allowClipping: true])
        }
        if let old = record?.still, old != still.path { try? FileManager.default.removeItem(atPath: old) }
        let r = Record(packID: item.pack.id, packName: item.pack.name, still: still.path, saved: saved, applied: Date())
        try JSONEncoder().encode(r).write(to: recordURL, options: .atomic)
        record = r
        EventLog.shared.log("lock-screen still: wallpaper set to the still of \(item.pack.name) on \(NSScreen.screens.count) display(s); previous saved")
    }

    /// Puts back the wallpaper each display had before.
    func restore() throws {
        guard let r = record else { return }
        let ws = NSWorkspace.shared
        for saved in r.saved {
            let screen = NSScreen.screens.first { $0.displayID == saved.displayID } ?? (r.saved.count == 1 ? NSScreen.main : nil)
            guard let screen else { continue }
            var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let s = saved.scaling { options[.imageScaling] = s }
            if let c = saved.allowClipping { options[.allowClipping] = c }
            try ws.setDesktopImageURL(URL(fileURLWithPath: saved.url), for: screen, options: options)
        }
        try? FileManager.default.removeItem(atPath: r.still)
        try? FileManager.default.removeItem(at: recordURL)
        record = nil
        EventLog.shared.log("lock-screen still: previous wallpaper restored")
    }
}
