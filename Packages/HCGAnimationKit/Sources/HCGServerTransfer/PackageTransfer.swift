//
//  PackageTransfer.swift
//  HCGServerTransfer — Hakmi Capital Group
//
//  Moves whole animation packages between this Mac and an approved HCG Server folder.
//
//  Upload: the package is validated locally (hashes included), each asset is uploaded with its manifest SHA-256 (the
//  server refuses to commit a mismatch), and `manifest.json` goes last — a remote package without a manifest is
//  incomplete and is never offered for download.
//
//  Download: the manifest is fetched first and checked (format, version, safe paths, limits) before any other
//  request; only the files it lists are fetched, each verified against the manifest; the complete folder is then
//  validated with PackageReader in a staging folder and only after that moved into the library.
//

import Foundation
import HCGAnimationFormat
import HCGAnimationPack

public struct RemotePackage: Equatable, Sendable, Identifiable {
    /// Path of the `.hcganim` folder inside the root.
    public var path: String
    public var manifest: PackageManifest?
    /// Why the manifest could not be read (incomplete upload, newer format, invalid).
    public var problem: String?
    public var id: String { path }
    public var name: String { manifest?.name ?? (path as NSString).lastPathComponent }
}

extension HCGServerClient {
    /// The folder name used on the server: `<Name>-<version>.hcganim`, plain characters only.
    public static func remoteFolderName(for m: PackageManifest) -> String {
        let cleaned = m.name.unicodeScalars.map { s -> Character in
            CharacterSet.alphanumerics.contains(s) && s.isASCII ? Character(s) : "-"
        }
        var base = String(cleaned).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        if base.isEmpty { base = "Animation" }
        return "\(base.prefix(60))-\(m.version).\(PackageFormat.fileExtension)"
    }

    /// Uploads a validated package into `directory` (created if needed). Returns the remote package path.
    @discardableResult
    public func uploadPackage(folder: URL, root: String, directory: String, overwrite: Bool = false,
                              progress: ((String, Int64, Int64) -> Void)? = nil) async throws -> String {
        let pkg = try PackageReader.load(folder: folder, verifyHashes: true)
        let dir = directory.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard dir.isEmpty || PackagePath.isSafe(dir, maxDepth: 6) else {
            throw HCGServerError(status: 0, code: "bad_path", message: "The server folder \(directory) is not allowed.")
        }
        let name = Self.remoteFolderName(for: pkg.manifest)
        let remote = dir.isEmpty ? name : dir + "/" + name
        if !dir.isEmpty { try await mkdirs(root: root, path: dir) }
        if !overwrite {
            let existing = try await list(root: root, path: dir.isEmpty ? "." : dir)
            if existing.contains(where: { $0.name == name }) {
                throw HCGServerError(status: 409, code: "exists",
                                     message: "\(name) is already on the server. Export a new version, or choose to replace it.")
            }
        }
        try await mkdir(root: root, path: remote)
        let total = pkg.manifest.totalBytes
        var done: Int64 = 0
        for a in pkg.manifest.assets {
            let sub = (a.file as NSString).deletingLastPathComponent
            if !sub.isEmpty { try await mkdirs(root: root, path: remote + "/" + sub) }
            let local = PackagePath.resolve(a.file, in: pkg.folder)!
            let r = try await upload(file: local, root: root, path: remote + "/" + a.file, overwrite: overwrite) { sent, _ in
                progress?(a.file, done + sent, total)
            }
            guard r.sha256 == a.sha256 else {
                throw HCGServerError(status: 0, code: "checksum", message: "The server stored a different \(a.file).")
            }
            done += a.bytes
        }
        try await upload(file: pkg.folder.appendingPathComponent(PackageFormat.manifestFile), root: root,
                         path: remote + "/" + PackageFormat.manifestFile, overwrite: overwrite)
        progress?(PackageFormat.manifestFile, total, total)
        return remote
    }

    /// Lists the `.hcganim` folders in `directory` with their manifests.
    public func browsePackages(root: String, directory: String) async throws -> [RemotePackage] {
        let dir = directory.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let entries = try await list(root: root, path: dir.isEmpty ? "." : dir)
        var out: [RemotePackage] = []
        for e in entries where e.isDir && e.name.lowercased().hasSuffix("." + PackageFormat.fileExtension) {
            let path = dir.isEmpty ? e.name : dir + "/" + e.name
            do {
                let m = try await fetchManifest(root: root, packagePath: path)
                out.append(RemotePackage(path: path, manifest: m, problem: nil))
            } catch {
                out.append(RemotePackage(path: path, manifest: nil, problem: (error as? LocalizedError)?.errorDescription ?? "\(error)"))
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func fetchManifest(root: String, packagePath: String) async throws -> PackageManifest {
        let manifestPath = packagePath + "/" + PackageFormat.manifestFile
        let st: ServerFileEntry
        do { st = try await stat(root: root, path: manifestPath) } catch let e as HCGServerError where e.status == 404 {
            throw HCGServerError(status: 404, code: "incomplete", message: "Incomplete upload (no manifest).")
        }
        guard st.size <= PackageLimits.standard.maxManifestBytes else {
            throw HCGServerError(status: 0, code: "too_large", message: "The manifest is too large.")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hcg-manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try await download(root: root, path: manifestPath, to: tmp, maxBytes: PackageLimits.standard.maxManifestBytes)
        return try PackageReader.decodeManifest(try Data(contentsOf: tmp))
    }

    /// Downloads, verifies and installs a package into `library`. Returns the validated package in its final place.
    public func downloadPackage(root: String, packagePath: String, into library: URL, replace: Bool = false,
                                progress: ((String, Int64, Int64) -> Void)? = nil) async throws -> AnimationPackage {
        let limits = PackageLimits.standard
        let manifest = try await fetchManifest(root: root, packagePath: packagePath)
        // Check paths and limits before the first media request.
        guard manifest.assets.count <= limits.maxAssets, manifest.totalBytes <= limits.maxTotalBytes else {
            throw HCGServerError(status: 0, code: "too_large", message: "The package exceeds the size or asset limits.")
        }
        for a in manifest.assets {
            guard PackagePath.isSafe(a.file), a.file != PackageFormat.manifestFile, a.bytes <= limits.maxBytes(a.kind) else {
                throw HCGServerError(status: 0, code: "bad_path", message: "The package lists an unsafe or oversized file (\(a.file)).")
            }
        }
        let fm = FileManager.default
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let staging = library.appendingPathComponent(".download-\(UUID().uuidString.prefix(8)).\(PackageFormat.fileExtension)")
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var done: Int64 = 0
        for a in manifest.assets {
            let dest = PackagePath.resolve(a.file, in: staging)!
            try await download(root: root, path: packagePath + "/" + a.file, to: dest, expectedSHA256: a.sha256,
                               expectedBytes: a.bytes, maxBytes: limits.maxBytes(a.kind))
            done += a.bytes
            progress?(a.file, done, manifest.totalBytes)
        }
        // The manifest's original bytes, fetched again last: it must still be the manifest that was checked first
        // (a package replaced on the server mid-download is refused, never mixed).
        let manifestDest = staging.appendingPathComponent(PackageFormat.manifestFile)
        try await download(root: root, path: packagePath + "/" + PackageFormat.manifestFile, to: manifestDest,
                           maxBytes: limits.maxManifestBytes)
        guard try PackageReader.decodeManifest(try Data(contentsOf: manifestDest)) == manifest else {
            throw HCGServerError(status: 0, code: "changed", message: "The package changed on the server during the download.")
        }
        _ = try PackageReader.load(folder: staging, limits: limits, verifyHashes: true)
        let final = library.appendingPathComponent((packagePath as NSString).lastPathComponent)
        if fm.fileExists(atPath: final.path) {
            guard replace else {
                throw HCGServerError(status: 409, code: "exists", message: "\(final.lastPathComponent) is already in the library.")
            }
            try fm.removeItem(at: final)
        }
        try fm.moveItem(at: staging, to: final)
        return try PackageReader.load(folder: final, limits: limits, verifyHashes: false)
    }
}
