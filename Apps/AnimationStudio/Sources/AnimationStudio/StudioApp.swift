//
//  StudioApp.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  Command-line options:
//    --self-test --out DIR [--media clip.mp4] [--report file.json]   build, animate, save, reopen, export; exit
//    --open-sample                                                   start with the HCG Orbit sample project
//    --open PATH.hcgstudio                                           open a project
//

import AppKit
import HCGAnimationFormat
import HCGStudioCore
import SwiftUI

extension StudioModel {
    static let shared = StudioModel()
}

@main
struct AnimationStudioApp: App {
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var delegate
    @ObservedObject private var model = StudioModel.shared

    var body: some Scene {
        // The main window is an AppKit window hosting SwiftUI (created by the app delegate), which opens reliably
        // however the app is launched; this scene carries the menus and the Settings window.
        Settings {
            Form {
                LabeledContent("Drafts", value: StudioPaths.drafts.path)
                LabeledContent("Exports", value: StudioPaths.exports.path)
                LabeledContent("HCG Server downloads", value: StudioPaths.downloads.path)
                LabeledContent("Version", value: StudioInfo.version)
            }
            .padding(20)
            .frame(width: 560)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project") { model.newProject() }.keyboardShortcut("n")
                Button("New Project from Sample (HCG Orbit)") { model.newSampleProject() }
                Button("Open Project…") { model.openWithPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Import Video or Image…") { model.importMedia() }.keyboardShortcut("i")
                Button("Export Animation Package…") { model.showExport = true }.keyboardShortcut("e")
                Button("HCG Server…") { model.showServer = true }
            }
            CommandMenu("Object") {
                ForEach([GeometryKind.box, .sphere, .cylinder, .cone, .torus, .plane], id: \.self) { k in
                    Button("Add \(k.title)") { model.addObject(k) }
                }
                Button("Add Group") { var id = ""; model.edit { id = $0.addGroup() }; model.selection = id }
                Divider()
                Button("Delete Selected Object") { model.deleteSelection() }.keyboardShortcut(.delete, modifiers: [.command])
            }
            CommandMenu("Playback") {
                Button("Play / Pause") { model.transport.toggle() }
                Button("Rewind") { model.transport.stop() }.keyboardShortcut(.leftArrow, modifiers: [.command])
            }
        }
    }
}

final class StudioAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var mainWindow: NSWindow?

    @MainActor
    func showMainWindow() {
        if let w = mainWindow { w.makeKeyAndOrderFront(nil); return }
        let root = ContentView()
            .environmentObject(StudioModel.shared)
            .frame(minWidth: 900, minHeight: 600)
            .preferredColorScheme(.dark)
        let w = NSWindow(contentViewController: NSHostingController(rootView: root))
        w.title = "Animation Studio ⭐"
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        w.setContentSize(NSSize(width: min(1440, screen.width - 24), height: min(900, screen.height - 40)))
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setFrameAutosaveName("AnimationStudioMain")
        w.center()
        mainWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        MainActor.assumeIsolated {
            showMainWindow()
            let model = StudioModel.shared
            if args.contains("--self-test") {
                Task { @MainActor in
                    let code = await StudioSelfTest.run(model: model, arguments: args)
                    exit(code)
                }
                return
            }
            if args.contains("--open-sample") { model.newSampleProject() }
            if let i = args.firstIndex(of: "--open"), i + 1 < args.count { model.open(URL(fileURLWithPath: args[i + 1])) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for u in urls where u.pathExtension == ProjectFormat.fileExtension { StudioModel.shared.open(u) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { showMainWindow() }
        return true
    }
}

struct ContentView: View {
    @EnvironmentObject var model: StudioModel
    @State private var showInspector = true
    @State private var showSidebar = true

    var body: some View {
        // Three explicit panes (hierarchy + assets | viewport + timeline | inspector): they never auto-collapse,
        // whatever the window size.
        HSplitView {
            if showSidebar {
                SidebarView()
                    .frame(minWidth: 200, idealWidth: 250, maxWidth: 380)
            }
            VSplitView {
                Viewport(model: model, transport: model.transport)
                    .frame(minWidth: 360, minHeight: 280)
                    .overlay(alignment: .topLeading) {
                        Text("Drag to orbit · scroll to zoom · click to select")
                            .font(.caption2).foregroundStyle(.secondary).padding(8)
                    }
                TimelineView(transport: model.transport)
                    .frame(minHeight: 150, idealHeight: 210)
            }
            .layoutPriority(1)
            if showInspector {
                InspectorView(transport: model.transport)
                    .frame(minWidth: 260, idealWidth: 310, maxWidth: 440)
            }
        }
        .navigationTitle(model.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    ForEach([GeometryKind.box, .sphere, .cylinder, .cone, .torus, .plane], id: \.self) { k in
                        Button(k.title) { model.addObject(k) }
                    }
                } label: { Label("Add Object", systemImage: "plus.square.on.square") }
                    .help("Add a 3D object")
                Button { model.importMedia() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .help("Import a video or image (2D media in the 3D scene)")
                Button { model.transport.toggle() } label: {
                    Label("Play", systemImage: model.transport.isPlaying ? "pause.fill" : "play.fill")
                }
                .help("Preview playback")
                Button { model.showServer = true } label: { Label("HCG Server", systemImage: "server.rack") }
                    .help("Browse and transfer approved animation packages")
                Button { model.showExport = true } label: { Label("Export", systemImage: "shippingbox") }
                    .help("Export a versioned animation package")
                Button { showSidebar.toggle() } label: { Label("Sidebar", systemImage: "sidebar.left") }
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
            }
        }
        .overlay(alignment: .bottom) {
            if let b = model.banner {
                HStack {
                    Image(systemName: b.isError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    Text(b.text).lineLimit(3).textSelection(.enabled)
                    Button { model.banner = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(10)
                .background(b.isError ? Color.red.opacity(0.85) : Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                .padding(.bottom, 230)
                .task(id: b) {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    if model.banner == b { model.banner = nil }
                }
            }
        }
        .sheet(isPresented: $model.showExport) { ExportSheet().environmentObject(model) }
        .sheet(isPresented: $model.showServer) { ServerPanel().environmentObject(model) }
    }
}
