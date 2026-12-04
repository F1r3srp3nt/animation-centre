//
//  Sidebar.swift
//  HCG Animation Center for Mac — Hakmi Capital Group
//
//  Brand header · navigation (Library, Desktop, Screen Saver / Lock Screen, Catalog, Compatibility) · the media library
//  (search, sort, large thumbnails, editable names, placement badges, illuminated selection) · playback dock.
//  Obsidian / navy surfaces with chrome edges, cyan selection and restrained violet light. Resizable (HSplitView),
//  keyboard navigable (↑/↓ in the library, ⌘F search, Return renames) and labelled for VoiceOver.
//

import AppKit
import HCGAnimationPack
import SwiftUI

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focus: Field?

    enum Field: Hashable { case search, library }

    var body: some View {
        VStack(spacing: 0) {
            BrandHeader()
            NavigationSection()
            Rectangle().fill(HCG.chromeEdge).frame(height: 1).padding(.horizontal, 14).padding(.vertical, 6)
            LibraryHeader(focus: $focus)
            LibraryList(focus: $focus)
            PlaybackDock()
        }
        .background(SidebarBackground())
    }
}

struct SidebarBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [HCG.navy, HCG.obsidian], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [HCG.violet.opacity(0.16), .clear], center: UnitPoint(x: 0.1, y: 0.0), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [HCG.cyan.opacity(0.06), .clear], center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 260)
            HStack { Spacer(); Rectangle().fill(HCG.chromeEdge).frame(width: 1) }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Brand

struct BrandHeader: View {
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let logo = BrandAssets.logo {
                Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(height: 38)
                    .accessibilityLabel("HCG")
            } else {
                // The official asset is missing: say so rather than imitate the mark.
                Text("HCG").font(.system(size: 13, weight: .bold)).foregroundStyle(HCG.textSecondary)
                    .help("HCG logo asset missing (Resources/hcg-logo.png)")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Animation Center").font(.system(size: 14, weight: .semibold)).foregroundStyle(HCG.chrome)
                Text("Hakmi Capital Group").font(.system(size: 10)).foregroundStyle(HCG.textMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 34).padding(.bottom, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("HCG Animation Center")
    }
}

enum BrandAssets {
    /// The founder-provided HCG wordmark (Resources/hcg-logo.png; see Resources/BRANDING.md).
    static let logo: NSImage? = {
        if let url = Bundle.main.url(forResource: "hcg-logo", withExtension: "png"), let i = NSImage(contentsOf: url) { return i }
        if let repo = BundledResources.samplesFolder?.deletingLastPathComponent() {
            return NSImage(contentsOf: repo.appendingPathComponent("Apps/HCGAnimationCenter/Resources/hcg-logo.png"))
        }
        return nil
    }()
}

// MARK: - Navigation

struct NavigationSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Destination.allCases) { d in
                NavRow(destination: d, selected: model.destination == d, detail: detail(d)) {
                    model.destination = d
                }
            }
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation")
    }

    private func detail(_ d: Destination) -> (String, Color)? {
        switch d {
        case .library: return ("\(model.items.count)", HCG.textMuted)
        case .desktop: return model.desktop.status.isActive ? ("●", model.desktop.status.colour) : nil
        case .screenSaver: return model.screenSaver.installed != nil ? ("●", HCG.violet) : nil
        default: return nil
        }
    }
}

struct NavRow: View {
    let destination: Destination
    let selected: Bool
    let detail: (String, Color)?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: destination.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? HCG.cyan : HCG.textSecondary)
                    .frame(width: 20)
                Text(destination.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? HCG.text : HCG.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let detail {
                    Text(detail.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(detail.1).monospacedDigit()
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(IlluminatedBackground(selected: selected, hovering: hovering, radius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(destination.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The refined selection: a lit navy card with a cyan edge and a little violet light — not a flat blue fill.
struct IlluminatedBackground: View {
    let selected: Bool
    var hovering = false
    var radius: CGFloat = 10

    var body: some View {
        ZStack(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: radius)
                    .fill(LinearGradient(colors: [HCG.navyRaised, HCG.navy.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: radius)
                    .fill(RadialGradient(colors: [HCG.violet.opacity(0.18), .clear], center: .topTrailing, startRadius: 0, endRadius: 160))
                RoundedRectangle(cornerRadius: radius)
                    .stroke(LinearGradient(colors: [HCG.cyan.opacity(0.75), HCG.cyan.opacity(0.15)], startPoint: .leading, endPoint: .trailing), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5).fill(HCG.cyan).frame(width: 3).padding(.vertical, 7)
                    .shadow(color: HCG.cyan.opacity(0.9), radius: 4)
            } else if hovering {
                RoundedRectangle(cornerRadius: radius).fill(Color.white.opacity(0.04))
                RoundedRectangle(cornerRadius: radius).stroke(HCG.chromeEdge, lineWidth: 1)
            }
        }
        .shadow(color: selected ? HCG.cyan.opacity(0.18) : .clear, radius: 8)
    }
}

// MARK: - Library

struct LibraryHeader: View {
    @EnvironmentObject var model: AppModel
    var focus: FocusState<Sidebar.Field?>.Binding

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("LIBRARY").font(.system(size: 10, weight: .semibold)).tracking(1.4).foregroundStyle(HCG.textMuted)
                Spacer()
                Button { model.chooseFilesToImport() } label: {
                    Label("Import", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .help("Import MP4, MOV or GIF files (⌘O), or drop them on the window")
                .keyboardShortcut("o", modifiers: [.command])
                .accessibilityLabel("Import clips")
            }
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(HCG.textMuted).font(.system(size: 11))
                    TextField("Search", text: $model.librarySearch)
                        .textFieldStyle(.plain).font(.system(size: 12))
                        .focused(focus, equals: .search)
                        .onSubmit { focus.wrappedValue = .library }
                        .accessibilityLabel("Search the library")
                    if !model.librarySearch.isEmpty {
                        Button { model.librarySearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(HCG.textMuted).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(HCG.obsidian.opacity(0.8)))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(focus.wrappedValue == .search ? HCG.cyan.opacity(0.6) : Color.white.opacity(0.08)))
                Menu {
                    Picker("Sort by", selection: $model.librarySort) {
                        ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .semibold))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(HCG.textSecondary)
                .help("Sort: \(model.librarySort.title)")
                .accessibilityLabel("Sort library, currently \(model.librarySort.title)")
            }
            // ⌘F focuses search.
            Button("Search") { focus.wrappedValue = .search }.keyboardShortcut("f", modifiers: [.command])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.bottom, 6)
    }
}

struct LibraryList: View {
    @EnvironmentObject var model: AppModel
    var focus: FocusState<Sidebar.Field?>.Binding
    @State private var renaming: String?

    var body: some View {
        let items = model.visibleItems
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(items) { item in
                        LibraryCard(item: item,
                                    selected: model.selectedID == item.id && model.destination == .library,
                                    badges: model.badges(for: item),
                                    renaming: renaming == item.id,
                                    onSelect: { select(item.id) },
                                    onRename: { renaming = item.id },
                                    onCommitName: { name in model.rename(item, to: name); renaming = nil; focus.wrappedValue = .library })
                            .id(item.id)
                    }
                    if items.isEmpty {
                        Text(model.items.isEmpty ? "No clips yet — Import one." : "No match for “\(model.librarySearch)”.")
                            .font(.system(size: 12)).foregroundStyle(HCG.textMuted).padding(.top, 20)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .focusable()
            .focused(focus, equals: .library)
            .focusEffectDisabled()
            .onAppear { if let id = model.selectedID { proxy.scrollTo(id, anchor: .center) } }
            .onChange(of: model.selectedID) { _, id in if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } }
            .onKeyPress(.downArrow) { move(+1, in: items, proxy: proxy); return .handled }
            .onKeyPress(.upArrow) { move(-1, in: items, proxy: proxy); return .handled }
            .onKeyPress(.return) {
                guard renaming == nil, let id = model.selectedID else { return .ignored }
                renaming = id
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Library, \(items.count) items")
        }
    }

    private func select(_ id: String) {
        model.selectedID = id
        model.destination = .library
        focus.wrappedValue = .library
    }

    private func move(_ delta: Int, in items: [LibraryItem], proxy: ScrollViewProxy) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == model.selectedID } ?? (delta > 0 ? -1 : items.count)
        let next = max(0, min(items.count - 1, current + delta))
        select(items[next].id)
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(items[next].id) }
    }
}

struct LibraryCard: View {
    let item: LibraryItem
    let selected: Bool
    let badges: [PlacementBadge]
    let renaming: Bool
    let onSelect: () -> Void
    let onRename: () -> Void
    let onCommitName: (String) -> Void
    @EnvironmentObject var model: AppModel
    @State private var thumb: NSImage?
    @State private var hovering = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(HCG.obsidian)
                if let thumb { Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill) }
                else { Image(systemName: "film").foregroundStyle(HCG.textMuted) }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? HCG.cyan.opacity(0.7) : Color.white.opacity(0.10), lineWidth: 1))
            .shadow(color: selected ? HCG.cyan.opacity(0.25) : .black.opacity(0.4), radius: selected ? 6 : 3)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                if renaming {
                    TextField("Name", text: $draft)
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(HCG.text)
                        .focused($nameFocused)
                        .onSubmit { onCommitName(draft) }
                        .onExitCommand { onCommitName(item.pack.name) }
                        .onAppear { draft = item.pack.name; nameFocused = true }
                        .accessibilityLabel("Name")
                } else {
                    Text(item.pack.name)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(HCG.text)
                        .lineLimit(2).truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("\(Int(item.pack.media.width))×\(Int(item.pack.media.height)) · \(formatSeconds(item.pack.media.duration))")
                    .font(.system(size: 11)).foregroundStyle(HCG.textSecondary).lineLimit(1).monospacedDigit()
                Text("\(formatBytes(item.pack.totalBytes)) · \(item.pack.media.codec ?? item.pack.media.origin)")
                    .font(.system(size: 10)).foregroundStyle(HCG.textMuted).lineLimit(1)
                if !badges.isEmpty {
                    HStack(spacing: 4) { ForEach(badges, id: \.self) { BadgeView(badge: $0) } }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(IlluminatedBackground(selected: selected, hovering: hovering, radius: 11))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onSelect(); onRename() }
        .onTapGesture { onSelect() }
        .onHover { hovering = $0 }
        .help(item.details)
        .task(id: item.posterURL) { if let url = item.posterURL { thumb = NSImage(contentsOf: url) } }
        .contextMenu {
            Button("Rename…") { onSelect(); onRename() }
            Button("Apply to Desktop") { model.selectedID = item.id; model.applySelectedToDesktop() }
            Button("Install as Screen Saver") { Task { await model.screenSaver.install(item) } }
            Button("Export Pack…") { model.exportPack(item) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.folder]) }
            Divider()
            Button("Move to Trash", role: .destructive) { model.delete(item) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: "Rename") { onSelect(); onRename() }
        .accessibilityAction(named: "Apply to Desktop") { model.selectedID = item.id; model.applySelectedToDesktop() }
    }

    private var accessibilityText: String {
        var parts = [item.pack.name, "\(Int(item.pack.media.width)) by \(Int(item.pack.media.height))", formatSeconds(item.pack.media.duration)]
        if !badges.isEmpty { parts.append("in use as " + badges.map(\.rawValue).joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }
}

struct BadgeView: View {
    let badge: PlacementBadge
    var colour: Color {
        switch badge {
        case .desktop: return HCG.cyan
        case .screenSaver: return HCG.violet
        case .lockStill: return HCG.silver
        }
    }

    var body: some View {
        Text(badge.rawValue.uppercased())
            .font(.system(size: 9, weight: .bold)).tracking(0.6)
            .foregroundStyle(colour)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(colour.opacity(0.12)))
            .overlay(Capsule().stroke(colour.opacity(0.45), lineWidth: 0.75))
            .fixedSize()
    }
}

// MARK: - Playback dock

struct PlaybackDock: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let status = model.desktop.status
        let item = model.items.first { $0.id == model.desktop.appliedPackID }
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(HCG.obsidian)
                if let url = item?.posterURL, let img = NSImage(contentsOf: url) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "display").foregroundStyle(HCG.textMuted).font(.system(size: 13))
                }
            }
            .frame(width: 52, height: 30).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12)))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.desktop.appliedName ?? "Desktop")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(HCG.text)
                    .lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
                    .help(model.desktop.appliedName ?? "Nothing on the desktop")
                HStack(spacing: 5) {
                    Circle().fill(status.colour).frame(width: 6, height: 6)
                    Text(status.isActive ? status.label : "Not playing")
                        .font(.system(size: 10)).foregroundStyle(HCG.textSecondary).lineLimit(1).truncationMode(.tail)
                        .help(status.label)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if status.isActive {
                DockButton(systemImage: model.desktop.isPausedByUser ? "play.fill" : "pause.fill",
                           label: model.desktop.isPausedByUser ? "Resume" : "Pause") {
                    if model.desktop.isPausedByUser { model.desktop.resume() } else { model.desktop.pause() }
                }
                DockButton(systemImage: "stop.fill", label: "Stop and restore the desktop") { model.stopDesktop() }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(
            ZStack {
                HCG.obsidian.opacity(0.92)
                Rectangle().fill(HCG.chromeEdge).frame(height: 1).frame(maxHeight: .infinity, alignment: .top)
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Desktop playback")
    }
}

struct DockButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering ? HCG.cyan : HCG.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(HCG.navyRaised))
                .overlay(Circle().stroke(HCG.chromeEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
