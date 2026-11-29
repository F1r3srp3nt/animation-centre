//
//  PackagesView.swift
//  Animation Center - macOS — Hakmi Capital Group
//
//  Animation packages: import and preview `.hcganim` packages and plain videos, drive them with their declarative
//  controls, put them on the desktop (all displays or chosen ones), see what they contain and where they run.
//  The capability report window says what this Mac and macOS version support.
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGAnimationPlayer
import SwiftUI
import UniformTypeIdentifiers

struct PackagesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var library: PackageLibrary
    @ObservedObject var desktop: SceneDesktopPlayer
    @ObservedObject var preview: HCGAnimationPlayerController
    @State private var rate = 1.0
    @State private var importing = false

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $library.selectedID) {
                    ForEach(library.items) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).bold()
                            Text("\(item.package.isVideoOnly ? "Video" : "3D scene") · \(item.package.manifest.version) · \(ByteCountFormatter.string(fromByteCount: item.package.manifest.totalBytes, countStyle: .file))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(Optional(item.id))
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.folder]) }
                            Button("Delete", role: .destructive) { library.delete(item) }
                        }
                    }
                }
                Divider()
                HStack {
                    Button { chooseImport() } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                    if importing { ProgressView().controlSize(.small) }
                    Spacer()
                }
                .padding(8)
            }
            .frame(minWidth: 230, idealWidth: 260, maxWidth: 360)

            if let item = library.selected {
                detail(item)
            } else {
                Text("Import an animation package (.hcganim) exported from Animation Studio ⭐, or a video.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { loadPreview() }
        .onChange(of: library.selectedID) { _, _ in loadPreview() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { importURL(url) } }
                }
            }
            return true
        }
    }

    // MARK: Detail

    func detail(_ item: PackageItem) -> some View {
        let m = item.package.manifest
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HCGAnimationView(controller: preview)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottomLeading) {
                        Text(preview.status?.summary ?? "").font(.caption.monospaced()).padding(6)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6)).padding(8)
                    }
                transport(item)
                desktopBox(item)
                infoBox(item, m)
            }
            .padding(16)
        }
        .frame(minWidth: 620)
    }

    func transport(_ item: PackageItem) -> some View {
        GroupBox("Preview controls (the package's declarative commands)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { preview.send(.play) } label: { Label("Play", systemImage: "play.fill") }
                    Button { preview.send(.pause) } label: { Label("Pause", systemImage: "pause.fill") }
                    Button { preview.send(.stop) } label: { Label("Stop", systemImage: "stop.fill") }
                    Toggle("Loop", isOn: Binding(get: { preview.status?.loop ?? true }, set: { preview.send(.setLoop($0)) }))
                    Spacer()
                    Text("Rate")
                    Slider(value: $rate, in: 0.25...3, onEditingChanged: { _ in preview.send(.setRate(rate)) }).frame(width: 140)
                    Text(String(format: "%.2f×", rate)).monospacedDigit()
                }
                let events = item.package.manifest.controls.hostEvents
                if !events.isEmpty {
                    HStack {
                        Text("Host events:").font(.caption)
                        ForEach(events, id: \.self) { e in Button(e) { preview.trigger(e) }.font(.caption.monospaced()) }
                    }
                }
                ForEach(item.package.manifest.controls.parameters) { p in
                    parameterControl(p)
                }
                if let e = preview.errorMessage { Text(e).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    @ViewBuilder
    func parameterControl(_ p: ParameterSpec) -> some View {
        switch p.type {
        case .color:
            ColorPicker("\(p.name) (\(p.id))", selection: Binding(get: {
                let c = p.defaultValue.color ?? .white
                return Color(nsColor: NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1))
            }, set: { c in
                if let ns = NSColor(c).usingColorSpace(.sRGB) {
                    preview.setParameter(p.id, .color(RGBAColor(r: ns.redComponent, g: ns.greenComponent, b: ns.blueComponent)))
                }
            }), supportsOpacity: false)
        case .scalar:
            HStack {
                Text("\(p.name) (\(p.id))")
                Slider(value: Binding(get: { p.defaultValue.scalar ?? 1 }, set: { preview.setParameter(p.id, .scalar($0)) }),
                       in: (p.min ?? 0)...(p.max ?? 4))
            }
        case .bool:
            Toggle("\(p.name) (\(p.id))", isOn: Binding(get: { p.defaultValue.bool ?? false }, set: { preview.setParameter(p.id, .bool($0)) }))
        case .vector:
            EmptyView()
        }
    }

    func desktopBox(_ item: PackageItem) -> some View {
        GroupBox("Desktop") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(desktop.isActive ? "\(desktop.applied?.name ?? "") — \(desktop.statusText)" : desktop.statusText)
                        .font(.callout)
                    Spacer()
                    if desktop.isActive {
                        Button(desktop.userPaused ? "Resume" : "Pause") { desktop.userPaused ? desktop.resume() : desktop.pause() }
                        Button("Stop and Restore Desktop") { desktop.stop() }
                    }
                    Button("Use on Desktop") { model.applyPackageToDesktop(item, displays: desktop.displays) }
                        .keyboardShortcut(.return, modifiers: [.command])
                }
                HStack {
                    Text("Displays:")
                    Picker("", selection: Binding(get: { displayChoice }, set: { setDisplayChoice($0) })) {
                        Text("All displays (\(NSScreen.screens.count))").tag(UInt32(0))
                        ForEach(NSScreen.screens, id: \.displayID) { s in
                            Text("\(s.localizedName) only (\(Int(s.frame.width))×\(Int(s.frame.height)))").tag(s.displayID)
                        }
                    }
                    .frame(width: 320)
                    if item.package.isVideoOnly {
                        Picker("Scaling", selection: Binding(get: { desktop.scaling ?? item.package.manifest.playback.scaling },
                                                             set: { desktop.scaling = $0 })) {
                            Text("Fill").tag(Scaling.fill)
                            Text("Fit").tag(Scaling.fit)
                        }
                        .frame(width: 180)
                    }
                }
                Text("Draws behind the icons on every Space; the system wallpaper is never changed, so Stop always restores it. Pauses while the Mac sleeps, the screen is locked or covered; follows Reduce Motion and Low Power. Max 30 fps for 3D.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    var displayChoice: UInt32 {
        if case .only(let ids) = desktop.displays, let first = ids.first { return first }
        return 0
    }

    func setDisplayChoice(_ id: UInt32) {
        desktop.displays = id == 0 ? .all : .only([id])
    }

    func infoBox(_ item: PackageItem, _ m: PackageManifest) -> some View {
        GroupBox("Package") {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(m.name) \(m.version) · \(m.generator.app) \(m.generator.version) · \(m.created)").font(.callout)
                Text("id \(m.id)").font(.caption.monospaced()).textSelection(.enabled)
                ForEach(m.assets) { a in
                    Text("\(a.kind.rawValue) \(a.id) — \(a.file) · \(ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file)) · sha256 \(a.sha256.prefix(12))…\(a.dependencies.isEmpty ? "" : " · needs \(a.dependencies.joined(separator: ", "))")")
                        .font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                Divider()
                ForEach(TargetCompatibility.evaluate(ContentSummary(package: item.package))) { r in
                    Text("\(r.status.symbol) \(r.target.title): \(r.notes.joined(separator: " "))").font(.caption)
                }
                ForEach(item.package.warnings, id: \.self) { Text("⚠️ \($0)").font(.caption) }
            }
        }
    }

    // MARK: Actions

    private func loadPreview() {
        guard let item = library.selected else { return }
        rate = item.package.manifest.playback.rate
        preview.load(item.package)
        if model.monitor.overrideReduceMotion == false { preview.view?.ignoreReduceMotion = true }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie,
                                     UTType(filenameExtension: PackageFormat.fileExtension, conformingTo: .package) ?? .package]
        panel.message = "Choose animation packages (.hcganim) or videos (MP4, MOV)"
        guard panel.runModal() == .OK else { return }
        for u in panel.urls { importURL(u) }
    }

    func importURL(_ url: URL) {
        if url.pathExtension == PackageFormat.fileExtension {
            do { try library.importPackage(url) } catch { model.banner = Banner(text: error.localizedDescription, isError: true) }
            return
        }
        importing = true
        Task {
            do { try await library.importVideo(url) } catch { model.banner = Banner(text: error.localizedDescription, isError: true) }
            importing = false
        }
    }
}

struct CapabilityView: View {
    @State private var report = CapabilityReport.current()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("What this Mac supports").font(.title2.bold())
                Text("\(report.macOS) · \(report.model) · \(report.architecture) · \(report.processor) · \(String(format: "%.0f", report.memoryGB)) GB · GPU \(report.gpu)")
                    .font(.callout).textSelection(.enabled)
                GroupBox("Displays") {
                    VStack(alignment: .leading) {
                        ForEach(report.displays, id: \.id) { d in
                            Text("\(d.name): \(d.points) pt, \(d.pixels) px @\(String(format: "%.0f", d.scale))×, up to \(d.maxFramesPerSecond) Hz\(d.maxEDR > 1 ? String(format: ", EDR ×%.1f", d.maxEDR) : "")")
                                .font(.caption)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Now") {
                    Text("Reduce Motion \(report.reduceMotion ? "on" : "off") · Low Power Mode \(report.lowPowerMode ? "on" : "off") · thermal \(report.thermalState) · hardware decode: \(report.hardwareDecode.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value ? "yes" : "no")" }.joined(separator: ", "))")
                        .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Animation features") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.features) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(symbol(f.status)) \(f.title) — \(f.status.rawValue)").bold()
                                Text(f.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("Refresh") { report = CapabilityReport.current() }
                    Button("Save as JSON…") {
                        let p = NSSavePanel()
                        p.nameFieldStringValue = "animation-capabilities.json"
                        if p.runModal() == .OK, let u = p.url { try? report.jsonData().write(to: u) }
                    }
                    Spacer()
                    Text("Sources: docs/MACOS-SYSTEM-SURFACES.md (Apple documentation, checked 2026-11-28)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .frame(minWidth: 680, minHeight: 560)
    }

    func symbol(_ s: CapabilityReport.Feature.Status) -> String {
        switch s {
        case .available: return "✅"
        case .availableNotUsed: return "☑️"
        case .planned: return "🗺️"
        case .profileOnly: return "🏢"
        case .unsupported: return "⛔"
        case .unavailable: return "❌"
        }
    }
}
