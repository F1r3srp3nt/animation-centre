//
//  Panels.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  Scene hierarchy, asset library, inspector and keyframe timeline.
//

import AppKit
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import HCGStudioCore
import SwiftUI

let studioAccent = Color(red: 1, green: 0.78, blue: 0.2)

// MARK: - Sidebar: hierarchy, assets, recent projects

struct SidebarView: View {
    @EnvironmentObject var model: StudioModel

    var body: some View {
        List(selection: Binding(get: { model.selection }, set: { model.selection = $0 })) {
            Section("Scene") {
                ForEach(rows, id: \.node.id) { row in
                    HStack(spacing: 6) {
                        Image(systemName: icon(row.node))
                            .foregroundStyle(row.node.geometry == nil ? Color.secondary : studioAccent)
                            .frame(width: 16)
                        Text(row.node.name)
                        if !model.project.scene.tracks(for: row.node.id).isEmpty {
                            Image(systemName: "diamond.fill").font(.system(size: 7)).foregroundStyle(studioAccent)
                        }
                    }
                    .padding(.leading, CGFloat(row.depth) * 14)
                    .tag(Optional(row.node.id))
                    .contextMenu {
                        Button("Delete", role: .destructive) { model.selection = row.node.id; model.deleteSelection() }
                        Menu("Parent") {
                            Button("None") { model.edit { $0.setParent(row.node.id, to: nil) } }
                            ForEach(model.project.scene.nodes.filter { $0.id != row.node.id }) { n in
                                Button(n.name) {
                                    model.edit { $0.setParent(row.node.id, to: n.id) }
                                }
                            }
                        }
                    }
                }
            }
            Section("Asset Library") {
                if model.project.assets.isEmpty {
                    Text("Import videos or images to use them on planes or as the background.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.project.assets) { a in
                    HStack {
                        Image(systemName: a.kind == .video ? "film" : "photo")
                        VStack(alignment: .leading) {
                            Text(a.name).lineLimit(1)
                            Text("\(Int(a.media?.width ?? 0))×\(Int(a.media?.height ?? 0))\(a.media?.duration.map { String(format: " · %.1f s", $0) } ?? "") · \(ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button("Add to Scene on a Plane") { model.addPlane(for: a.id) }
                        Button("Use as Background") { model.useAsBackground(a.id) }
                        Divider()
                        Button("Remove from Project", role: .destructive) { model.removeAsset(a.id) }
                    }
                }
                Button { model.importMedia() } label: { Label("Import Video or Image…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderless)
            }
            if !model.recent.isEmpty {
                Section("Recent Projects") {
                    ForEach(model.recent, id: \.self) { u in
                        Button { model.open(u) } label: {
                            Label(u.deletingPathExtension().lastPathComponent, systemImage: "doc")
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    struct Row { var node: SceneNode; var depth: Int }

    var rows: [Row] {
        let nodes = model.project.scene.nodes
        var out: [Row] = []
        func add(_ parent: String?, _ depth: Int) {
            for n in nodes where n.parent == parent {
                out.append(Row(node: n, depth: depth))
                if depth < 16 { add(n.id, depth + 1) }
            }
        }
        add(nil, 0)
        return out
    }

    func icon(_ n: SceneNode) -> String {
        switch n.geometry?.kind {
        case .box: return "cube"
        case .sphere: return "circle"
        case .cylinder: return "cylinder"
        case .cone: return "cone"
        case .torus: return "circle.circle"
        case .plane: return "square"
        case .videoPlane: return "play.rectangle"
        case .imagePlane: return "photo"
        case nil: return "folder"
        }
    }
}

// MARK: - Inspector

struct InspectorView: View {
    @EnvironmentObject var model: StudioModel
    @ObservedObject var transport: Transport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let n = model.selectedNode {
                    objectInspector(n)
                } else {
                    sceneInspector
                }
            }
            .padding(14)
        }
    }

    // Object

    @ViewBuilder
    func objectInspector(_ n: SceneNode) -> some View {
        let s = model.evaluated(n.id) ?? NodeState(n)
        GroupBox("Object") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name", text: Binding(get: { n.name }, set: { v in model.edit { $0.updateObject(n.id) { $0.name = String(v.prefix(120)) } } }))
                Text("\(n.geometry?.kind.title ?? "Group") · id \(n.id)").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                if let g = n.geometry { geometryFields(n, g) }
            }
        }
        GroupBox("Transform at \(String(format: "%.2f", transport.time)) s") {
            VStack(alignment: .leading, spacing: 8) {
                vectorRow(n, .position, s.position)
                vectorRow(n, .rotation, s.rotation)
                vectorRow(n, .scale, s.scale)
                Text("Animated properties (◆) record a keyframe at the playhead when edited.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        GroupBox("Appearance") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    keyButton(n, .color)
                    ColorPicker("Colour", selection: Binding(get: { Color(nsColor: s.color.platformColorForUI) }, set: { c in
                        if let rgba = RGBAColor(c) { model.setValue(n.id, .color, .color(rgba)) }
                    }), supportsOpacity: false)
                }
                HStack {
                    keyButton(n, .opacity)
                    Text("Opacity").frame(width: 70, alignment: .leading)
                    Slider(value: Binding(get: { s.opacity }, set: { model.setValue(n.id, .opacity, .scalar($0)) }), in: 0...1)
                }
                HStack {
                    keyButton(n, .visible)
                    Toggle("Visible", isOn: Binding(get: { s.visible }, set: { model.setValue(n.id, .visible, .bool($0)) }))
                }
                if n.geometry?.kind.usesAsset == false {
                    HStack {
                        Text("Metalness").frame(width: 80, alignment: .leading)
                        Slider(value: Binding(get: { n.material.metalness }, set: { v in model.edit { $0.updateObject(n.id) { $0.material.metalness = v } } }), in: 0...1)
                    }
                    HStack {
                        Text("Roughness").frame(width: 80, alignment: .leading)
                        Slider(value: Binding(get: { n.material.roughness }, set: { v in model.edit { $0.updateObject(n.id) { $0.material.roughness = v } } }), in: 0...1)
                    }
                    Button("Expose Colour as a Package Parameter") {
                        model.edit { _ = $0.exposeColorParameter(node: n.id) }
                        model.say("Hosts can now recolour \(n.name) with setParameter(\"accent\", #RRGGBB).")
                    }
                }
            }
        }
        Button(role: .destructive) { model.deleteSelection() } label: { Label("Delete Object", systemImage: "trash") }
    }

    func geometryFields(_ n: SceneNode, _ g: Geometry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch g.kind {
            case .box:
                geoField(n, g, "Width", \.width); geoField(n, g, "Height", \.height)
                geoField(n, g, "Depth", \.depth); geoField(n, g, "Chamfer", \.chamfer)
            case .sphere:
                geoField(n, g, "Radius", \.radius)
            case .cylinder, .cone:
                geoField(n, g, "Radius", \.radius); geoField(n, g, "Height", \.height)
            case .torus:
                geoField(n, g, "Radius", \.radius); geoField(n, g, "Pipe", \.pipeRadius)
            case .plane, .videoPlane, .imagePlane:
                geoField(n, g, "Width", \.width); geoField(n, g, "Height", \.height)
            }
        }
    }

    func geoField(_ n: SceneNode, _ g: Geometry, _ title: String, _ kp: WritableKeyPath<Geometry, Double>) -> some View {
        HStack {
            Text(title).frame(width: 70, alignment: .leading).font(.caption)
            TextField(title, value: Binding(get: { g[keyPath: kp] }, set: { v in
                model.edit { $0.updateObject(n.id) { $0.geometry?[keyPath: kp] = min(max(v, 0), 1000) } }
            }), format: .number.precision(.fractionLength(0...3)))
        }
    }

    func vectorRow(_ n: SceneNode, _ p: AnimatableProperty, _ v: Vec3) -> some View {
        HStack(spacing: 4) {
            keyButton(n, p)
            Text(p.title).frame(width: 58, alignment: .leading).font(.caption)
            ForEach(0..<3, id: \.self) { i in
                TextField("", value: Binding(get: { v.components[i] }, set: { x in
                    var c = v.components
                    c[i] = x
                    model.setValue(n.id, p, .vector(Vec3(c[0], c[1], c[2])))
                }), format: .number.precision(.fractionLength(0...3)))
                .frame(minWidth: 52)
            }
        }
    }

    func keyButton(_ n: SceneNode, _ p: AnimatableProperty) -> some View {
        let animated = model.isAnimated(n.id, p)
        let onKey = model.project.scene.tracks.first { $0.node == n.id && $0.property == p }?
            .keyframes.contains { abs($0.time - transport.time) < 0.001 } ?? false
        return Button {
            if onKey { model.removeKey(n.id, p) } else { model.keyCurrent(n.id, p) }
        } label: {
            Image(systemName: onKey ? "diamond.fill" : "diamond")
                .foregroundStyle(animated ? studioAccent : Color.secondary)
        }
        .buttonStyle(.borderless)
        .help(onKey ? "Remove the keyframe at the playhead" : "Add a keyframe at the playhead")
    }

    // Scene

    var sceneInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Project") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name", text: Binding(get: { model.project.name }, set: { v in model.edit { $0.name = String(v.prefix(120)) } }))
                    Text("Package id \(model.project.id)").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Last export: \(model.project.lastExportedVersion ?? "never")").font(.caption2).foregroundStyle(.secondary)
                }
            }
            GroupBox("Timeline") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Duration (s)")
                        TextField("", value: Binding(get: { model.project.scene.duration }, set: { v in model.edit { $0.setDuration(v) } }),
                                  format: .number.precision(.fractionLength(0...2)))
                    }
                    Picker("Frame rate", selection: Binding(get: { model.project.scene.frameRate }, set: { v in model.edit { $0.scene.frameRate = v } })) {
                        ForEach([24, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                }
            }
            GroupBox("Scene") {
                VStack(alignment: .leading, spacing: 8) {
                    ColorPicker("Background", selection: Binding(get: { Color(nsColor: model.project.scene.background.color.platformColorForUI) }, set: { c in
                        if let rgba = RGBAColor(c) { model.edit { $0.scene.background.color = rgba } }
                    }), supportsOpacity: false)
                    if model.project.scene.background.asset != nil {
                        Button("Remove Background Media") { model.useAsBackground(nil) }
                    }
                    vectorEdit("Camera", model.project.scene.camera.position) { v in model.edit { $0.scene.camera.position = v } }
                    vectorEdit("Look at", model.project.scene.camera.target) { v in model.edit { $0.scene.camera.target = v } }
                    HStack {
                        Text("Field of view")
                        Slider(value: Binding(get: { model.project.scene.camera.fieldOfView }, set: { v in model.edit { $0.scene.camera.fieldOfView = v } }), in: 15...100)
                    }
                }
            }
            GroupBox("Playback in players") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Loop", isOn: Binding(get: { model.project.playback.loop }, set: { v in model.edit { $0.playback.loop = v } }))
                    Toggle("Autoplay (Animation Center, previews)", isOn: Binding(get: { model.project.playback.autoplay }, set: { v in model.edit { $0.playback.autoplay = v } }))
                    Picker("Reduce Motion", selection: Binding(get: { model.project.playback.reduceMotion }, set: { v in model.edit { $0.playback.reduceMotion = v } })) {
                        Text("Show still frame").tag(MotionPolicy.still)
                        Text("Keep playing").tag(MotionPolicy.play)
                    }
                    Picker("Low Power", selection: Binding(get: { model.project.playback.lowPower }, set: { v in model.edit { $0.playback.lowPower = v } })) {
                        Text("Still frame").tag(PowerPolicy.still)
                        Text("Keep playing").tag(PowerPolicy.play)
                        Text("Hide (normal background)").tag(PowerPolicy.system)
                    }
                    HStack {
                        Text("Still frame at")
                        Slider(value: Binding(get: { model.project.playback.stillTime }, set: { v in model.edit { $0.playback.stillTime = v } }),
                               in: 0...max(model.project.scene.duration, 0.1))
                        Text(String(format: "%.1f s", model.project.playback.stillTime)).monospacedDigit()
                    }
                }
            }
            GroupBox("Controls for host apps") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.project.controls.triggers) { t in
                        Text("\(t.event) → \(t.actions.map(\.name).joined(separator: ", "))").font(.caption.monospaced())
                    }
                    ForEach(model.project.controls.parameters) { p in
                        Text("parameter \(p.id) (\(p.type.rawValue))").font(.caption.monospaced())
                    }
                    if model.project.controls.parameter("speed") == nil {
                        Button("Add a Speed Parameter") { model.edit { $0.exposeSpeedParameter() } }
                    }
                    Text("Packages contain only these declarative commands — never code.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    func vectorEdit(_ title: String, _ v: Vec3, _ set: @escaping (Vec3) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).frame(width: 58, alignment: .leading).font(.caption)
            ForEach(0..<3, id: \.self) { i in
                TextField("", value: Binding(get: { v.components[i] }, set: { x in
                    var c = v.components; c[i] = x; set(Vec3(c[0], c[1], c[2]))
                }), format: .number.precision(.fractionLength(0...2)))
            }
        }
    }
}

extension RGBAColor {
    var platformColorForUI: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    init?(_ c: Color) {
        guard let ns = NSColor(c).usingColorSpace(.sRGB) else { return nil }
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent), a: Double(ns.alphaComponent))
    }
}

// MARK: - Timeline

struct TimelineView: View {
    @EnvironmentObject var model: StudioModel
    @ObservedObject var transport: Transport

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { transport.stop() } label: { Image(systemName: "backward.end.fill") }.help("Stop and rewind")
                Button { transport.toggle() } label: { Image(systemName: transport.isPlaying ? "pause.fill" : "play.fill") }
                    .keyboardShortcut(.space, modifiers: [])
                    .help("Play / pause the preview (Space)")
                Toggle(isOn: $transport.loop) { Image(systemName: "repeat") }.toggleStyle(.button).help("Loop the preview")
                Text(String(format: "%.2f / %.2f s", transport.time, model.project.scene.duration)).monospacedDigit().font(.caption)
                Spacer()
                if let id = model.selection {
                    Menu {
                        ForEach(AnimatableProperty.trackable, id: \.self) { p in
                            Button("Key \(p.title)") { model.keyCurrent(id, p) }
                        }
                    } label: { Label("Add Keyframe", systemImage: "diamond") }
                        .fixedSize()
                        .help("Record the selected object's value at the playhead")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            GeometryReader { geo in
                let labelWidth: CGFloat = 150
                let width = max(geo.size.width - labelWidth - 16, 50)
                let d = max(model.project.scene.duration, 0.001)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ruler(width: width, duration: d).padding(.leading, labelWidth)
                        ForEach(model.project.scene.tracks) { tr in
                            HStack(spacing: 0) {
                                Text("\(model.project.scene.node(tr.node)?.name ?? tr.node) · \(tr.property.title)")
                                    .font(.caption).lineLimit(1).frame(width: labelWidth, alignment: .leading)
                                    .foregroundStyle(tr.node == model.selection ? studioAccent : Color.primary)
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Color.white.opacity(0.04)).frame(width: width, height: 18)
                                    ForEach(Array(tr.keyframes.enumerated()), id: \.offset) { _, k in
                                        Image(systemName: "diamond.fill").font(.system(size: 9))
                                            .foregroundStyle(studioAccent)
                                            .offset(x: CGFloat(k.time / d) * width - 4)
                                            .onTapGesture { transport.pause(); transport.time = k.time; model.selection = tr.node }
                                            .help(String(format: "%.2f s — %@", k.time, k.easing.rawValue))
                                    }
                                }
                            }
                            .frame(height: 22)
                        }
                        if model.project.scene.tracks.isEmpty {
                            Text("No keyframes yet. Select an object, move the playhead, change a value and press ◆.")
                                .font(.caption).foregroundStyle(.secondary).padding(.leading, labelWidth).padding(.top, 8)
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(studioAccent).frame(width: 1.5)
                        .offset(x: labelWidth + CGFloat(transport.time / d) * width)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    guard g.startLocation.x > labelWidth else { return }
                    transport.pause()
                    transport.time = min(max(Double((g.location.x - labelWidth) / width) * d, 0), d)
                })
            }
        }
    }

    func ruler(width: CGFloat, duration d: Double) -> some View {
        let step = d <= 5 ? 0.5 : (d <= 20 ? 1 : 5)
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color.clear).frame(width: width, height: 18)
            ForEach(Array(stride(from: 0.0, through: d + 1e-9, by: step)), id: \.self) { t in
                Text(t == t.rounded() ? "\(Int(t))s" : "").font(.system(size: 9)).foregroundStyle(.secondary)
                    .offset(x: CGFloat(t / d) * width)
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: t == t.rounded() ? 8 : 4)
                    .offset(x: CGFloat(t / d) * width, y: 6)
            }
        }
    }
}
