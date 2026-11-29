//
//  HCGServerClient.swift
//  HCGServerTransfer — Hakmi Capital Group
//
//  Client for the file contract HCG Server already has (HCG-Server `contracts/v1`, `docs/API.md`): the local
//  administration API on loopback, authenticated with the agent's local admin token — the same path HCG ADS's
//  development storage adapter uses. Nothing here is invented: every endpoint, header and error code below exists
//  in HCG Server v1.
//
//    GET  /healthz                                          (unauthenticated)
//    GET  /api/v1/devices                                   paired devices
//    GET  /api/v1/storage/resolve?logicalName=              approved folder by logical name
//    GET  /api/v1/devices/{dev}/files/roots|list|stat       browse ({dev} = "local" or a paired device id)
//    GET  /api/v1/devices/{dev}/files/content?hash=1        download; X-HCG-SHA256 header
//    POST /api/v1/devices/{dev}/files/mkdir
//    POST /api/v1/devices/{dev}/files/uploads               staged upload {root,path,size,sha256,overwrite}
//    PUT  /api/v1/devices/{dev}/files/uploads/{id}?offset=  chunk; X-HCG-Chunk-SHA256; 409 offset_mismatch
//    POST /api/v1/devices/{dev}/files/uploads/{id}/commit   whole-file SHA-256 must match (422 integrity)
//
//  Who may do what in the HCG ecosystem (identity, roles, App Access) is decided by HCG Connect and the central ERP,
//  not here. This client only talks to an HCG Server the user runs, with that server's own local admin token, and
//  only to folders the server's owner approved. See docs/HCG-SERVER-INTEGRATION.md for what is still needed from
//  HCG Server and HCG Connect before anything beyond this local path is possible.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HCGAnimationFormat
import HCGAnimationPack

public struct HCGServerError: Error, Equatable, LocalizedError, CustomStringConvertible {
    public var status: Int
    /// HCG Server's stable error code (`unauthorized`, `root_not_granted`, `allocation_exceeded`, `integrity`, …) or
    /// a client-side code (`not_loopback`, `bad_response`, `checksum`, `exists`, `transport`).
    public var code: String
    public var message: String

    public init(status: Int, code: String, message: String) {
        self.status = status; self.code = code; self.message = message
    }

    public var errorDescription: String? { message }
    public var description: String { "\(code) (\(status)): \(message)" }

    var friendly: String {
        switch code {
        case "unauthorized": return "HCG Server refused the admin token. Copy it again with `hcg-agent admin-url`."
        case "bad_host": return "HCG Server only serves its administration API on loopback."
        case "root_not_granted", "permission_denied": return "This folder is not shared with this Mac on that device."
        case "allocation_exceeded": return "The approved folder's allocation is full."
        case "insufficient_space": return "The server is out of free space (its reserve is protected)."
        case "integrity": return "The server's SHA-256 check failed; the upload was discarded."
        case "maintenance": return "HCG Server is in maintenance mode."
        default: return message
        }
    }
}

public struct ServerHealth: Equatable, Sendable, Codable {
    public var status: String
    public var apiVersion: String
    public var agentVersion: String
}

public struct ServerDevice: Equatable, Sendable, Codable, Identifiable {
    public var deviceId: String
    public var name: String
    public var platform: String?
    public var state: String?
    public var id: String { deviceId }
}

public struct ServerRoot: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var logicalName: String?
    public var role: String?
    public var readOnly: Bool?
    public var availableBytes: UInt64?
}

public struct ServerFileEntry: Equatable, Sendable, Codable {
    public var name: String
    public var path: String
    public var isDir: Bool
    public var size: Int64
    public var modTime: String?
    public var sha256: String?
}

struct ListResponse: Codable { var root: String; var path: String; var entries: [ServerFileEntry] }

public struct UploadSession: Equatable, Sendable, Codable {
    public var id: String
    public var size: Int64
    public var received: Int64
    public var status: String
}

public struct CommitResult: Equatable, Sendable, Codable {
    public var entry: ServerFileEntry
    public var sha256: String
    public var verified: Bool
}

struct ErrorBody: Codable { var error: String; var code: String }

public final class HCGServerClient: @unchecked Sendable {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:7600")!
    public static let chunkSize = 4 << 20 // HCG Server's own transfer chunk size

    public let baseURL: URL
    /// `local` or a paired device id: the agent relays to paired devices over its mutual-TLS device API.
    public let device: String
    private let token: String
    private let session: URLSession

    /// Only loopback `http://127.0.0.1:<port>`, `http://localhost:<port>` or `http://[::1]:<port>` is accepted: the
    /// administration API is never served anywhere else, and the admin token must never leave this Mac.
    public init(baseURL: URL = HCGServerClient.defaultBaseURL, token: String, device: String = "local",
                session: URLSession = URLSession(configuration: .ephemeral)) throws {
        guard baseURL.scheme == "http", let host = baseURL.host, ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host),
              baseURL.user == nil, baseURL.query == nil else {
            throw HCGServerError(status: 0, code: "not_loopback",
                                 message: "Only the local HCG Server administration API (http://127.0.0.1:<port>) is supported.")
        }
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 512, !t.contains(where: { $0.isWhitespace }) else {
            throw HCGServerError(status: 0, code: "unauthorized", message: "The admin token is empty or malformed.")
        }
        guard device == "local" || PackageReader.isValidID(device) else {
            throw HCGServerError(status: 0, code: "bad_device", message: "Invalid device id.")
        }
        self.baseURL = baseURL; self.token = t; self.device = device; self.session = session
    }

    // MARK: Browse

    public func health() async throws -> ServerHealth {
        try await json(ServerHealth.self, "GET", URL(string: "/healthz", relativeTo: baseURL)!.absoluteURL, auth: false)
    }

    public func devices() async throws -> [ServerDevice] {
        try await json([ServerDevice].self, "GET", api("/devices"))
    }

    public func roots() async throws -> [ServerRoot] {
        try await json([ServerRoot].self, "GET", files("/roots"))
    }

    /// The approved folder with this logical name on this server, or nil.
    public func resolve(logicalName: String) async throws -> ServerRoot? {
        do {
            return try await json(ServerRoot.self, "GET", api("/storage/resolve", ["logicalName": logicalName]))
        } catch let e as HCGServerError where e.code == "not_found" {
            return nil
        }
    }

    public func list(root: String, path: String) async throws -> [ServerFileEntry] {
        try await json(ListResponse.self, "GET", files("/list", ["root": root, "path": path])).entries
    }

    public func stat(root: String, path: String, hash: Bool = false) async throws -> ServerFileEntry {
        var q = ["root": root, "path": path]
        if hash { q["hash"] = "1" }
        return try await json(ServerFileEntry.self, "GET", files("/stat", q))
    }

    public func mkdir(root: String, path: String) async throws {
        do {
            _ = try await raw("POST", files("/mkdir"), body: try JSONEncoder().encode(["root": root, "path": path]))
        } catch let e as HCGServerError where e.code == "exists" {
            return
        }
    }

    /// Creates every folder of `path` (a/b/c).
    public func mkdirs(root: String, path: String) async throws {
        var cur = ""
        for part in path.split(separator: "/") {
            cur = cur.isEmpty ? String(part) : cur + "/" + part
            try await mkdir(root: root, path: cur)
        }
    }

    // MARK: Files

    /// Downloads one file. The server's `X-HCG-SHA256` and the bytes received must both equal `expectedSHA256`
    /// (when given) — otherwise nothing is written.
    public func download(root: String, path: String, to destination: URL, expectedSHA256: String? = nil,
                         expectedBytes: Int64? = nil, maxBytes: Int64 = 2 << 30) async throws {
        let url = files("/content", ["root": root, "path": path, "hash": "1"])
        var req = request("GET", url)
        req.timeoutInterval = 600
        let (tmp, resp) = try await downloadTask(req)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try check(resp, body: (try? Data(contentsOf: tmp)) ?? Data())
        let header = resp.value(forHTTPHeaderField: "X-HCG-SHA256")?.lowercased()
        let (hex, bytes) = try Checksum.sha256(of: tmp)
        guard bytes <= maxBytes else { throw HCGServerError(status: 0, code: "too_large", message: "\(path) is larger than allowed.") }
        if let h = header, h != hex {
            throw HCGServerError(status: 0, code: "checksum", message: "\(path) arrived damaged (it does not match the server's SHA-256).")
        }
        if let e = expectedSHA256, e != hex {
            throw HCGServerError(status: 0, code: "checksum", message: "\(path) on the server does not match the package manifest.")
        }
        if let b = expectedBytes, b != bytes {
            throw HCGServerError(status: 0, code: "checksum", message: "\(path) has \(bytes) bytes; expected \(b).")
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: tmp, to: destination)
    }

    /// Verified, resumable upload: staged on the server, per-chunk SHA-256, committed only when the whole file's
    /// SHA-256 matches. Resumes from the server's position after `409 offset_mismatch`.
    @discardableResult
    public func upload(file: URL, root: String, path: String, overwrite: Bool = false,
                       progress: ((Int64, Int64) -> Void)? = nil) async throws -> CommitResult {
        let (hex, size) = try Checksum.sha256(of: file)
        struct Create: Codable { var root: String; var path: String; var size: Int64; var sha256: String; var overwrite: Bool }
        var s = try await json(UploadSession.self, "POST", files("/uploads"),
                               body: try JSONEncoder().encode(Create(root: root, path: path, size: size, sha256: hex, overwrite: overwrite)))
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var attempts = 0
        do {
            while s.received < size {
                try handle.seek(toOffset: UInt64(s.received))
                let chunk = handle.readData(ofLength: Self.chunkSize)
                guard !chunk.isEmpty else { throw HCGServerError(status: 0, code: "io", message: "\(file.lastPathComponent) changed while uploading.") }
                var req = request("PUT", files("/uploads/\(s.id)", ["offset": String(s.received)]))
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                req.setValue(Checksum.sha256(chunk), forHTTPHeaderField: "X-HCG-Chunk-SHA256")
                req.httpBody = chunk
                do {
                    let (data, resp) = try await dataTask(req)
                    try check(resp, body: data)
                    s = try decode(UploadSession.self, data)
                } catch let e as HCGServerError where e.code == "offset_mismatch" && attempts < 3 {
                    attempts += 1
                    s = try await json(UploadSession.self, "GET", files("/uploads/\(s.id)"))
                }
                progress?(s.received, size)
            }
            let result = try await json(CommitResult.self, "POST", files("/uploads/\(s.id)/commit"))
            guard result.sha256 == hex, result.verified else {
                throw HCGServerError(status: 0, code: "checksum", message: "HCG Server did not confirm the SHA-256 of \(path).")
            }
            return result
        } catch {
            _ = try? await raw("DELETE", files("/uploads/\(s.id)"))
            throw error
        }
    }

    // MARK: HTTP

    func api(_ path: String, _ query: [String: String] = [:]) -> URL {
        var s = baseURL.absoluteString
        if s.hasSuffix("/") { s.removeLast() }
        s += "/api/v1" + path
        if !query.isEmpty {
            s += "?" + query.keys.sorted().map { "\($0)=\(Self.encode(query[$0]!))" }.joined(separator: "&")
        }
        return URL(string: s)!
    }

    func files(_ path: String, _ query: [String: String] = [:]) -> URL {
        api("/devices/\(device)/files" + path, query)
    }

    /// Strict query encoding (Go's parser treats `+` as a space, so it is encoded too).
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func request(_ method: String, _ url: URL, auth: Bool = true) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 60
        if auth { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    func raw(_ method: String, _ url: URL, body: Data? = nil, auth: Bool = true) async throws -> Data {
        var r = request(method, url, auth: auth)
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await dataTask(r)
        try check(resp, body: data)
        return data
    }

    func json<T: Decodable>(_ t: T.Type, _ method: String, _ url: URL, body: Data? = nil, auth: Bool = true) async throws -> T {
        try decode(t, try await raw(method, url, body: body, auth: auth))
    }

    func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(t, from: data) } catch {
            throw HCGServerError(status: 0, code: "bad_response", message: "HCG Server sent an unexpected response.")
        }
    }

    func check(_ resp: HTTPURLResponse, body: Data) throws {
        guard (200..<300).contains(resp.statusCode) else {
            if let e = try? JSONDecoder().decode(ErrorBody.self, from: body) {
                var err = HCGServerError(status: resp.statusCode, code: e.code, message: e.error)
                err.message = err.friendly
                throw err
            }
            throw HCGServerError(status: resp.statusCode, code: "http_\(resp.statusCode)", message: "HCG Server answered \(resp.statusCode).")
        }
    }

    func dataTask(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { cont in
            session.dataTask(with: r) { data, resp, err in
                if let err { cont.resume(throwing: HCGServerError(status: 0, code: "transport", message: "HCG Server is not reachable (\(err.localizedDescription))."))
                    return }
                guard let http = resp as? HTTPURLResponse else {
                    cont.resume(throwing: HCGServerError(status: 0, code: "transport", message: "No HTTP response.")); return
                }
                cont.resume(returning: (data ?? Data(), http))
            }.resume()
        }
    }

    func downloadTask(_ r: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { cont in
            session.downloadTask(with: r) { url, resp, err in
                if let err { cont.resume(throwing: HCGServerError(status: 0, code: "transport", message: "HCG Server is not reachable (\(err.localizedDescription))."))
                    return }
                guard let url, let http = resp as? HTTPURLResponse else {
                    cont.resume(throwing: HCGServerError(status: 0, code: "transport", message: "No HTTP response.")); return
                }
                // The system deletes `url` when this handler returns: keep our own copy.
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("hcg-dl-\(UUID().uuidString)")
                do {
                    try FileManager.default.moveItem(at: url, to: keep)
                    cont.resume(returning: (keep, http))
                } catch {
                    cont.resume(throwing: HCGServerError(status: 0, code: "io", message: "Could not keep the download: \(error.localizedDescription)"))
                }
            }.resume()
        }
    }
}
