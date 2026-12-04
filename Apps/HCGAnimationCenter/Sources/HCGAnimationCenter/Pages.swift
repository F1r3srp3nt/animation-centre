//
//  Pages.swift
//  HCG Animation Center for Mac — Hakmi Capital Group
//
//  Desktop and Screen Saver / Lock Screen pages: status per surface, what macOS allows there, and setup actions.
//

import AppKit
import HCGAnimationPack
import SwiftUI

struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold)).foregroundStyle(HCG.text)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(HCG.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Desktop

struct DesktopPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "Desktop", subtitle: "Plays a pack's Desktop placement behind your desktop icons on every display. Your system wallpaper is never changed, so Stop or Quit always shows it again.")
                HCGCard(title: "Now", systemImage: "display") {
                    StatusPill(text: model.desktop.status.label, color: model.desktop.status.colour)
                    if let name = model.desktop.appliedName { Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(HCG.text) }
                    HStack {
                        Button { model.applySelectedToDesktop() } label: { Label("Apply Selected to Desktop", systemImage: "display") }
                            .buttonStyle(PrimaryButtonStyle()).disabled(model.selected == nil)
                        if model.desktop.status.isActive {
                            Button(model.desktop.isPausedByUser ? "Resume" : "Pause") {
                                if model.desktop.isPausedByUser { model.desktop.resume() } else { model.desktop.pause() }
                            }.buttonStyle(SecondaryButtonStyle())
                            Button("Stop") { model.stopDesktop() }.buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
                HCGCard(title: "Displays", systemImage: "rectangle.on.rectangle") {
                    ForEach(NSScreen.screens, id: \.displayID) { s in
                        HStack {
                            Text(s.localizedName).foregroundStyle(HCG.text)
                            Spacer()
                            Text("\(Int(s.frame.width))×\(Int(s.frame.height)) pt @\(Int(s.backingScaleFactor))×")
                                .foregroundStyle(HCG.textSecondary).monospacedDigit()
                            Image(systemName: model.desktop.windows[s.displayID] != nil ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.desktop.windows[s.displayID] != nil ? HCG.success : HCG.textMuted)
                                .accessibilityLabel(model.desktop.windows[s.displayID] != nil ? "covered" : "not covered")
                        }
                        .font(.system(size: 12))
                    }
                }
                HCGCard(title: "Behaviour", systemImage: "slider.horizontal.3") {
                    Toggle("Keep playing when the editor closes (menu bar)", isOn: $model.keepPlaying)
                    Toggle("Resume the last animation when the app opens", isOn: $model.resumeOnLaunch)
                    Toggle("Still frame only (no video anywhere)", isOn: $model.stillOnly)
                    Text("Sleep, display sleep, screen lock and fast user switching pause playback; after 8 s the decoder is released. Reduce Motion, Low Power Mode and heat follow each placement's still-frame settings.")
                        .font(.system(size: 11)).foregroundStyle(HCG.textMuted)
                }
                HCGCard(title: "Sound", systemImage: "speaker.slash") {
                    Text("Silent by construction: the player is given only the clip's video track, so no audio is decoded and no audio device is opened. Imports keep the video track only. Nothing publishes Now Playing or takes the media keys.")
                        .font(.system(size: 11)).foregroundStyle(HCG.textSecondary)
                }
                HCGCard(title: "Conditions now", systemImage: "gauge.with.dots.needle.33percent") {
                    let c = model.monitor.conditions
                    conditionRow("Reduce Motion", c.reduceMotion)
                    conditionRow("Low Power Mode", c.lowPower)
                    conditionRow("Thermal pressure", c.thermalPressure)
                    conditionRow("Suspended", !model.monitor.suspensions.isEmpty, detail: model.monitor.suspensions.map(\.rawValue).joined(separator: ", "))
                }
            }
            .padding(24)
        }
    }

    private func conditionRow(_ title: String, _ on: Bool, detail: String = "") -> some View {
        HStack {
            Text(title).foregroundStyle(HCG.text)
            Spacer()
            Text(on ? (detail.isEmpty ? "On" : detail) : "Off").foregroundStyle(on ? HCG.warning : HCG.textMuted)
        }
        .font(.system(size: 12))
    }
}

// MARK: - Screen Saver / Lock Screen

struct ScreenSaverPage: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmRemove = false

    private var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion) (\(ProcessInfo.processInfo.operatingSystemVersionString))"
    }

    var body: some View {
        let saver = model.screenSaver
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "Screen Saver / Lock Screen",
                           subtitle: "macOS lets apps animate the desktop and the screen saver. While the Mac is locked, your animation shows through the screen saver; the Lock Screen itself and the login window can only show a still image (your system wallpaper). This Mac: \(macOS).")

                HCGCard(title: "Where your animation can show", systemImage: "square.stack.3d.up") {
                    SurfaceRow(number: 1, title: "Desktop", status: model.desktop.status.isActive ? .ok("Playing: \(model.desktop.appliedName ?? "")") : .action("Not playing — Apply to Desktop"),
                               note: "Animated. Behind the desktop icons, every display and Space.")
                    SurfaceRow(number: 2, title: "Screen saver", status: saverStatus,
                               note: "Animated (screen-saver placement: trim, loop, speed, scaling, still). Silent. Runs in macOS's screen-saver host, so it plays even with this app quit.")
                    SurfaceRow(number: 3, title: "Locking a signed-in session", status: saver.installed != nil ? .info("Animated while the screen saver runs") : .action("Install the screen saver first"),
                               note: "With “Require password after screen saver begins: Immediately”, starting the screen saver (hot corner, idle, or Start Now below) locks the Mac and shows the animation. Any key or click shows macOS's own password / Touch ID prompt. ⌃⌘Q shows the Lock Screen (still wallpaper); the screen saver starts on it after the idle time.")
                    SurfaceRow(number: 4, title: "Wake from sleep while locked", status: model.lockStill.isActive ? .info("Still frame (your poster)") : .info("System wallpaper (still)"),
                               note: "macOS shows the Lock Screen with the system wallpaper; the screen saver starts again after the idle time. Video is not possible here.")
                    SurfaceRow(number: 5, title: "Login after logout / restart (FileVault)", status: .limited("Still only — set by macOS"),
                               note: "The login window and the FileVault unlock screen are drawn before your session runs; no app or screen saver can animate them. They show a still derived from the system wallpaper; whether the FileVault screen picks up a changed wallpaper is macOS-controlled and not yet verified on your Mac.")
                }

                HCGCard(title: "Screen saver module", systemImage: "sparkles.tv") {
                    if let i = saver.installed {
                        Text("Installed: \(i.packName) · module \(i.version) (\(i.commit))\(i.installed.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")")
                            .font(.system(size: 12)).foregroundStyle(HCG.text)
                        Text(saver.installURL.path).font(.system(size: 10)).foregroundStyle(HCG.textMuted).textSelection(.enabled)
                    } else {
                        Text("Not installed.").font(.system(size: 12)).foregroundStyle(HCG.textSecondary)
                    }
                    HStack {
                        Button {
                            if let item = model.selected { Task { await saver.install(item) } }
                        } label: {
                            Label(saver.installed == nil ? "Install with “\(model.selected?.pack.name ?? "—")”" : "Update with “\(model.selected?.pack.name ?? "—")”",
                                  systemImage: "square.and.arrow.down").lineLimit(1)
                        }
                        .buttonStyle(PrimaryButtonStyle()).disabled(model.selected == nil || saver.busy)
                        if saver.busy { ProgressView().controlSize(.small) }
                    }
                    HStack {
                        Button("Open Screen Saver Settings") { saver.open(ScreenSaverIntegration.screenSaverSettings) }.buttonStyle(SecondaryButtonStyle())
                        Button("Start Now") { saver.startNow() }.buttonStyle(SecondaryButtonStyle()).disabled(saver.installed == nil)
                        Button("Remove…") { confirmRemove = true }.buttonStyle(SecondaryButtonStyle()).disabled(saver.installed == nil)
                    }
                    Text("Uses the pack's Screen Saver placement (edit it in the Library). The System Settings thumbnail shows the still.")
                        .font(.system(size: 11)).foregroundStyle(HCG.textMuted)
                }

                HCGCard(title: "Show it when you lock — setup", systemImage: "lock") {
                    SetupStep(n: 1, text: "Install the screen saver above.", done: saver.installed != nil)
                    SetupStep(n: 2, text: "System Settings › Screen Saver: select “HCG Animation”.", done: saver.selection == .selected,
                              action: ("Open", { saver.open(ScreenSaverIntegration.screenSaverSettings) }),
                              detail: saver.selection == .unknown && saver.installed != nil ? "Can't confirm the selection from here — check in System Settings." : nil)
                    SetupStep(n: 3, text: "System Settings › Lock Screen: “Require password after screen saver begins or display is turned off” → Immediately; set “Start Screen Saver when inactive”.", done: nil,
                              action: ("Open", { saver.open(ScreenSaverIntegration.lockScreenSettings) }))
                    SetupStep(n: 4, text: "Optional: System Settings › Desktop & Dock › Hot Corners… › “Start Screen Saver” to lock with the animation instantly.", done: nil,
                              action: ("Open", { saver.open(ScreenSaverIntegration.hotCornerSettings) }))
                    Text("Your password, Touch ID and Apple Watch unlock are unchanged: the module draws only the animation, takes no input and never sits above macOS's authentication.")
                        .font(.system(size: 11)).foregroundStyle(HCG.textMuted)
                }

                HCGCard(title: "Still-frame fallback (Lock Screen, wake, login window)", systemImage: "photo") {
                    if let r = model.lockStill.record {
                        Text("Active: your system wallpaper is the still of \(r.packName) (set \(r.applied.formatted(date: .abbreviated, time: .shortened))). Previous wallpaper saved for \(r.saved.count) display(s).")
                            .font(.system(size: 12)).foregroundStyle(HCG.text)
                        HStack {
                            Button("Use Selected Pack's Still") { applyStill() }.buttonStyle(SecondaryButtonStyle()).disabled(model.selected == nil)
                            Button("Restore My Wallpaper") { restoreStill() }.buttonStyle(PrimaryButtonStyle())
                        }
                    } else {
                        Text("Off. Turn on to make the system wallpaper — shown on the Lock Screen, after wake and at the login window — the still of the selected pack. Your current wallpaper is recorded per display and restored when you turn it off.")
                            .font(.system(size: 12)).foregroundStyle(HCG.textSecondary)
                        Button("Use “\(model.selected?.pack.name ?? "—")” Still as Wallpaper") { applyStill() }
                            .buttonStyle(SecondaryButtonStyle()).disabled(model.selected == nil)
                    }
                    Text("Limitation: an Apple aerial or dynamic wallpaper is restored as the same file and may need to be re-selected in System Settings › Wallpaper to animate again. Applies to the current Space on each display.")
                        .font(.system(size: 11)).foregroundStyle(HCG.textMuted)
                }
            }
            .padding(24)
        }
        .onAppear { saver.refresh() }
        .confirmationDialog("Remove the HCG Animation screen saver?", isPresented: $confirmRemove) {
            Button("Move to Trash", role: .destructive) { saver.remove() }
        } message: {
            Text("macOS will fall back to another screen saver; choose one in System Settings › Screen Saver.")
        }
        .onChange(of: saver.lastMessage) { _, m in if let m { model.banner = m } }
    }

    private var saverStatus: SurfaceRow.Status {
        guard let i = model.screenSaver.installed else { return .action("Not installed") }
        switch model.screenSaver.selection {
        case .selected: return .ok("Installed and selected: \(i.packName)")
        case .notSelected, .unknown: return .info("Installed: \(i.packName) — select it in System Settings")
        }
    }

    private func applyStill() {
        guard let item = model.selected else { return }
        do {
            try model.lockStill.enable(item)
            model.banner = Banner(text: "System wallpaper set to the still of \(item.pack.name). Lock (⌃⌘Q) to see it.", isError: false)
        } catch { model.banner = Banner(text: error.localizedDescription, isError: true) }
    }

    private func restoreStill() {
        do {
            try model.lockStill.restore()
            model.banner = Banner(text: "Your previous wallpaper is back.", isError: false)
        } catch { model.banner = Banner(text: error.localizedDescription, isError: true) }
    }
}

struct SurfaceRow: View {
    enum Status {
        case ok(String), info(String), action(String), limited(String)
        var text: String { switch self { case .ok(let t), .info(let t), .action(let t), .limited(let t): return t } }
        var colour: Color {
            switch self {
            case .ok: return HCG.success
            case .info: return HCG.blue
            case .action: return HCG.warning
            case .limited: return HCG.textMuted
            }
        }
    }

    let number: Int
    let title: String
    let status: Status
    let note: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.system(size: 12, weight: .bold)).foregroundStyle(HCG.onAccent)
                .frame(width: 22, height: 22).background(Circle().fill(HCG.chrome))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(HCG.text)
                    Spacer()
                    StatusPill(text: status.text, color: status.colour)
                }
                Text(note).font(.system(size: 11)).foregroundStyle(HCG.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct SetupStep: View {
    let n: Int
    let text: String
    let done: Bool?
    var action: (String, () -> Void)?
    var detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done == true ? "checkmark.circle.fill" : "\(n).circle")
                .foregroundStyle(done == true ? HCG.success : HCG.textSecondary)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.system(size: 12)).foregroundStyle(HCG.text).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(HCG.warning) }
            }
            Spacer()
            if let action { Button(action.0, action: action.1).buttonStyle(SecondaryButtonStyle()) }
        }
        .accessibilityElement(children: .combine)
    }
}
