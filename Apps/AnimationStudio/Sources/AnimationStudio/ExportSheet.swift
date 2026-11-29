//
//  ExportSheet.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  Export: the target compatibility report is computed from the project first; nothing is written until the user
//  exports, and blocking problems disable the button.
//

import AppKit
import HCGAnimationFormat
import HCGStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    @EnvironmentObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State private var destination: URL?
    @State private var pre: ExportPreflight?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Animation Package").font(.title2.bold())
            if let pre {
                Text("\(model.project.name) — version \(pre.version) · package id \(model.project.id)")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Uses: \(pre.features.map(\.rawValue).joined(separator: ", ")) · about \(ByteCountFormatter.string(fromByteCount: pre.estimatedBytes, countStyle: .file)) of media")
                    .font(.caption)
                GroupBox("Target compatibility") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(pre.reports) { r in
                            HStack(alignment: .top, spacing: 8) {
                                Text(r.status.symbol)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.target.title)").bold()
                                    Text("\(r.target.rawValue) · \(r.target.minimumOS)+ · \(r.status.rawValue)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    ForEach(r.notes, id: \.self) { Text($0).font(.caption) }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !pre.errors.isEmpty {
                    GroupBox("Fix before exporting") {
                        ForEach(pre.errors, id: \.self) { Text($0).foregroundStyle(.red).font(.callout) }
                    }
                }
                HStack {
                    Text("Save to:").font(.callout)
                    Text(destination?.path ?? "").font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…") { choose() }
                }
            }
            HStack {
                if let last = model.lastExport {
                    Button("Open Last Export in Animation Center - macOS") { model.openInAnimationCenter(last) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([last.folder]) }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export") {
                    guard let d = destination else { return }
                    if model.export(to: d) != nil { pre = model.preflight() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!(pre?.canExport ?? false) || destination == nil)
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear {
            pre = model.preflight()
            destination = model.defaultExportURL()
        }
    }

    private func choose() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(model.project.name).\(PackageFormat.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: PackageFormat.fileExtension, conformingTo: .package) ?? .package]
        if panel.runModal() == .OK, var u = panel.url {
            if u.pathExtension != PackageFormat.fileExtension { u.appendPathExtension(PackageFormat.fileExtension) }
            destination = u
        }
    }
}
