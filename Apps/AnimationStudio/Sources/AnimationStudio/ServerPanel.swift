//
//  ServerPanel.swift
//  Animation Studio ⭐ — Hakmi Capital Group
//
//  HCG Server connection panel: browse the approved folders of the HCG Server running on this Mac (and, through it,
//  paired devices), download verified animation packages, upload exports. Uses only HCG Server's existing v1 file
//  contract on the loopback administration API (HCGServerTransfer). Identity, roles and App Access stay with HCG
//  Connect and the ERP: this panel does not sign anyone in and grants nothing.
//
//  The admin token is held in memory, or — only if "Remember" is ticked — in this app's own Keychain item. It is
//  never written to projects, packages or logs.
//

import AppKit
import HCGAnimationFormat
import HCGServerTransfer
import HCGStudioCore
import Security
import SwiftUI
import UniformTypeIdentifiers

enum TokenKeychain {
    static let service = "com.hakmicapitalgroup.animationstudio.hcg-server-admin-token"

    static func load(account: String) -> String? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                  kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func save(_ token: String, account: String) {
        delete(account: account)
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                  kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(account: String) {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(q as CFDictionary)
    }
}

@MainActor
final class ServerPanelModel: ObservableObject {
    @Published var url = UserDefaults.standard.string(forKey: "hcgServerURL") ?? HCGServerClient.defaultBaseURL.absoluteString
    @Published var token = ""
    @Published var remember = false
    @Published var connected: ServerHealth?
    @Published var devices: [ServerDevice] = []
    @Published var device = "local"
    @Published var roots: [ServerRoot] = []
    @Published var root: String?
    @Published var directory = "packages"
    @Published var packages: [RemotePackage] = []
    @Published var busy: String?
    @Published var message: String?
    @Published var isError = false

    init() {
        if let t = TokenKeychain.load(account: url) { token = t; remember = true }
    }

    private func client() throws -> HCGServerClient {
        guard let u = URL(string: url) else { throw HCGServerError(status: 0, code: "not_loopback", message: "Invalid address.") }
        return try HCGServerClient(baseURL: u, token: token, device: device)
    }

    private func run(_ what: String, _ body: @escaping @MainActor () async throws -> String?) {
        busy = what
        message = nil
        Task {
            do {
                let m = try await body()
                message = m; isError = false
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; isError = true
            }
            busy = nil
        }
    }

    func loadTokenFile() {
        let p = NSOpenPanel()
        p.message = "Choose a file containing the HCG Server admin token (hcg-agent admin-url)"
        p.showsHiddenFiles = true
        guard p.runModal() == .OK, let u = p.url, let t = try? String(contentsOf: u, encoding: .utf8) else { return }
        token = t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func connect() {
        run("Connecting…") { [self] in
            let c = try client()
            let h = try await c.health()
            let rs = try await c.roots()
            let ds = (try? await HCGServerClient(baseURL: c.baseURL, token: token).devices()) ?? []
            connected = h
            roots = rs
            devices = ds
            if root == nil || !rs.contains(where: { $0.id == root }) {
                root = rs.first(where: { $0.logicalName?.hasPrefix("animation") == true })?.id ?? rs.first?.id
            }
            UserDefaults.standard.set(url, forKey: "hcgServerURL")
            if remember { TokenKeychain.save(token, account: url) } else { TokenKeychain.delete(account: url) }
            try await refreshPackages(c)
            return "Connected to HCG Server \(h.agentVersion) (API \(h.apiVersion)) — \(rs.count) approved folder(s)."
        }
    }

    func refresh() {
        run("Listing…") { [self] in try await refreshPackages(try client()); return nil }
    }

    private func refreshPackages(_ c: HCGServerClient) async throws {
        guard let r = root else { packages = []; return }
        do {
            packages = try await c.browsePackages(root: r, directory: directory)
        } catch let e as HCGServerError where e.status == 404 {
            packages = []
        }
    }

    func download(_ p: RemotePackage, studio: StudioModel) {
        guard let r = root else { return }
        run("Downloading \(p.name)…") { [self] in
            let pkg = try await client().downloadPackage(root: r, packagePath: p.path, into: StudioPaths.downloads, replace: true)
            studio.lastExport = pkg
            return "Downloaded and verified \(pkg.manifest.name) \(pkg.manifest.version) (\(pkg.manifest.assets.count) files, every SHA-256 checked) → \(pkg.folder.path)"
        }
    }

    func importMedia(of p: RemotePackage, studio: StudioModel) {
        guard let r = root else { return }
        run("Importing media from \(p.name)…") { [self] in
            let pkg = try await client().downloadPackage(root: r, packagePath: p.path, into: StudioPaths.downloads, replace: true)
            var n = 0
            for a in pkg.manifest.assets where (a.kind == .video || a.kind == .image) && a.id != pkg.manifest.poster {
                if let u = pkg.url(of: a.id), studio.importMedia(u, addToScene: false) != nil { n += 1 }
            }
            return "Imported \(n) verified media file(s) from \(pkg.manifest.name) into the project's asset library."
        }
    }

    func upload(_ folder: URL, overwrite: Bool) {
        guard let r = root else { return }
        run("Uploading…") { [self] in
            let c = try client()
            let remote = try await c.uploadPackage(folder: folder, root: r, directory: directory, overwrite: overwrite)
            try await refreshPackages(c)
            return "Uploaded to \(remote). HCG Server verified the SHA-256 of every file before committing it."
        }
    }
}

struct ServerPanel: View {
    @EnvironmentObject var model: StudioModel
    @StateObject private var s = ServerPanelModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("HCG Server").font(.title2.bold())
            Text("Approved folders on the HCG Server running on this Mac (and its paired devices). Uses HCG Server's local administration API; HCG Connect and the ERP remain the authority for accounts and App Access.")
                .font(.caption).foregroundStyle(.secondary)
            GroupBox("Connection") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("http://127.0.0.1:7600", text: $s.url).frame(width: 220)
                        SecureField("Admin token (hcg-agent admin-url)", text: $s.token)
                        Button("From File…") { s.loadTokenFile() }
                    }
                    HStack {
                        Toggle("Remember the token in the Keychain", isOn: $s.remember)
                        Spacer()
                        if let h = s.connected { Label("Connected · \(h.agentVersion)", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        Button("Connect") { s.connect() }.disabled(s.token.isEmpty || s.busy != nil)
                    }
                }
            }
            if s.connected != nil {
                GroupBox("Approved folder") {
                    HStack {
                        Picker("Device", selection: $s.device) {
                            Text("This Mac").tag("local")
                            ForEach(s.devices) { Text($0.name).tag($0.deviceId) }
                        }
                        .frame(width: 200)
                        .onChange(of: s.device) { _, _ in s.connect() }
                        Picker("Folder", selection: $s.root) {
                            ForEach(s.roots) { r in Text(r.logicalName.map { "\(r.name) (\($0))" } ?? r.name).tag(Optional(r.id)) }
                        }
                        TextField("Subfolder", text: $s.directory).frame(width: 120)
                        Button { s.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
                GroupBox("Animation packages") {
                    List(s.packages) { p in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.name).bold()
                                if let m = p.manifest {
                                    Text("\(m.version) · \(m.assets.count) files · \(ByteCountFormatter.string(fromByteCount: m.totalBytes, countStyle: .file)) · \(m.generator.app)")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(p.problem ?? "Unavailable").font(.caption).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if p.manifest != nil {
                                Button("Import Media") { s.importMedia(of: p, studio: model) }
                                Button("Download") { s.download(p, studio: model) }
                            }
                        }
                    }
                    .frame(minHeight: 160)
                    HStack {
                        Button("Upload Last Export") {
                            if let f = model.lastExport?.folder { s.upload(f, overwrite: false) }
                        }
                        .disabled(model.lastExport == nil)
                        Button("Upload a Package…") {
                            let p = NSOpenPanel()
                            p.canChooseDirectories = true
                            p.allowedContentTypes = [UTType(filenameExtension: PackageFormat.fileExtension, conformingTo: .package) ?? .package]
                            if p.runModal() == .OK, let u = p.url { s.upload(u, overwrite: false) }
                        }
                        Spacer()
                        Text("Remote rendering: planned (HCG Server has no render job contract yet).")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                if let b = s.busy { ProgressView().controlSize(.small); Text(b).font(.caption) }
                if let m = s.message { Text(m).font(.caption).foregroundStyle(s.isError ? .red : .secondary).textSelection(.enabled) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
    }
}
