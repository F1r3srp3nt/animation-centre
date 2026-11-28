//
//  hcganim — HCG animation package tool (Hakmi Capital Group)
//
//  Foundation only; runs on macOS and Linux with the same code as Animation Studio ⭐ and Animation Center - macOS.
//
//    hcganim validate <package.hcganim>                      full validation incl. every SHA-256
//    hcganim info <package.hcganim>                          manifest summary as JSON
//    hcganim compat <package.hcganim>                        target compatibility report
//    hcganim eval <package.hcganim> <seconds> [param=value]  evaluated object states at a time (JSON)
//    hcganim sample-project <out.hcgstudio>                  write the "HCG Orbit" sample project
//    hcganim import <project.hcgstudio> <media> --kind video|image --width W --height H [--duration S --codec avc1]
//                   [--plane] [--background]       copy media in; optionally show it on a plane / as background
//    hcganim export <project.hcgstudio> <out.hcganim> [--created ISO8601] [--poster poster.png]
//    hcganim server health|roots|devices|resolve|browse|upload|download   (see `hcganim server help`)
//
//  Server commands talk to the local HCG Server administration API only (http://127.0.0.1:<port>). The admin token is
//  read from a file (--token-file) or HCG_SERVER_TOKEN_FILE, never from the command line, and is never printed.
//

import Foundation
import HCGAnimationFormat
import HCGAnimationEngine
import HCGStudioCore
import HCGServerTransfer

func fail(_ m: String) -> Never {
    FileHandle.standardError.write(Data("hcganim: \(m)\n".utf8))
    exit(1)
}

func out(_ s: String) { print(s) }

func printJSON<T: Encodable>(_ v: T) {
    guard let d = try? CanonicalJSON.data(v) else { fail("could not encode output") }
    FileHandle.standardOutput.write(d)
}

func url(_ path: String) -> URL { URL(fileURLWithPath: path).standardizedFileURL }

func option(_ args: [String], _ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func positional(_ args: [String]) -> [String] {
    var r: [String] = [], skip = false
    for a in args {
        if skip { skip = false; continue }
        if a.hasPrefix("--") { skip = !["--overwrite", "--replace", "--plane", "--background"].contains(a); continue }
        r.append(a)
    }
    return r
}

func run<T>(_ body: @escaping () async throws -> T) -> T {
    var result: Result<T, Error>?
    let sem = DispatchSemaphore(value: 0)
    Task { do { result = .success(try await body()) } catch { result = .failure(error) }; sem.signal() }
    sem.wait()
    switch result! {
    case .success(let v): return v
    case .failure(let e): fail((e as? LocalizedError)?.errorDescription ?? "\(e)")
    }
}

func load(_ path: String, verify: Bool = true) -> AnimationPackage {
    do { return try PackageReader.load(folder: url(path), verifyHashes: verify) } catch {
        fail("\(path): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
    }
}

func parseValue(_ s: String) -> AnimValue? {
    if s == "true" { return .bool(true) }
    if s == "false" { return .bool(false) }
    if let d = Double(s) { return .scalar(d) }
    if let c = RGBAColor(hex: s) { return .color(c) }
    return nil
}

struct Info: Encodable {
    var id: String, version: String, name: String, entry: String, assets: Int, totalBytes: Int64
    var features: [EngineFeature], declaredTargets: [TargetID], hostEvents: [String], parameters: [String]
    var warnings: [String]
}

struct NodeOut: Encodable { var position: [Double]; var rotation: [Double]; var scale: [Double]; var opacity: Double; var color: String; var visible: Bool }

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { fail("usage: hcganim validate|info|compat|eval|sample-project|export|server …") }
let rest = Array(args.dropFirst())
let pos = positional(rest)

switch cmd {
case "validate":
    guard let p = pos.first else { fail("usage: hcganim validate <package>") }
    let pkg = load(p)
    out("valid: \(pkg.manifest.name) \(pkg.manifest.version) (\(pkg.manifest.id)), \(pkg.manifest.assets.count) assets, \(pkg.manifest.totalBytes) bytes, all SHA-256 verified")
    for w in pkg.warnings { out("warning: \(w)") }

case "info":
    guard let p = pos.first else { fail("usage: hcganim info <package>") }
    let pkg = load(p)
    let m = pkg.manifest
    printJSON(Info(id: m.id, version: m.version, name: m.name, entry: m.entry, assets: m.assets.count,
                   totalBytes: m.totalBytes, features: m.requires.features, declaredTargets: m.requires.targets,
                   hostEvents: m.controls.hostEvents, parameters: m.controls.parameters.map(\.id), warnings: pkg.warnings))

case "compat":
    guard let p = pos.first else { fail("usage: hcganim compat <package>") }
    let pkg = load(p)
    for r in TargetCompatibility.evaluate(ContentSummary(package: pkg)) {
        out("\(r.status.symbol) \(r.target.rawValue) — \(r.target.title)")
        for n in r.notes { out("    \(n)") }
    }

case "eval":
    guard pos.count >= 2, let t = Double(pos[1]) else { fail("usage: hcganim eval <package> <seconds> [param=value …]") }
    let pkg = load(pos[0])
    guard let scene = pkg.entryScene else { fail("the entry is not a scene") }
    var params: [String: AnimValue] = [:]
    for spec in pkg.manifest.controls.parameters { params[spec.id] = spec.defaultValue }
    for a in pos.dropFirst(2) {
        let kv = a.split(separator: "=", maxSplits: 1).map(String.init)
        guard kv.count == 2, let v = parseValue(kv[1]), let spec = pkg.manifest.controls.parameter(kv[0]),
              let ok = spec.accept(v) else { fail("bad parameter \(a)") }
        params[kv[0]] = ok
    }
    let e = SceneEvaluator.evaluate(scene, at: t, parameters: params)
    var o: [String: NodeOut] = [:]
    for (id, s) in e.nodes {
        o[id] = NodeOut(position: s.position.components, rotation: s.rotation.components, scale: s.scale.components,
                        opacity: s.opacity, color: s.color.hex, visible: s.visible)
    }
    printJSON(o)

case "sample-project":
    guard let p = pos.first else { fail("usage: hcganim sample-project <out.hcgstudio>") }
    do { try ProjectStore.save(SampleProjects.orbit(), to: url(p)) } catch { fail("\(error)") }
    out("wrote \(p)")

case "import":
    guard pos.count >= 2, let kind = option(rest, "--kind").flatMap(AssetKind.init(rawValue:)), kind != .scene,
          let w = option(rest, "--width").flatMap(Double.init), let h = option(rest, "--height").flatMap(Double.init)
    else { fail("usage: hcganim import <project> <media> --kind video|image --width W --height H [--duration S] [--codec C] [--plane] [--background]") }
    do {
        let projectURL = url(pos[0])
        var project = try ProjectStore.open(projectURL)
        let media = MediaInfo(width: w, height: h, duration: option(rest, "--duration").flatMap(Double.init),
                              codec: option(rest, "--codec"))
        let asset = try ProjectStore.importAsset(from: url(pos[1]), kind: kind, media: media, into: projectURL)
        project.addAsset(asset)
        if rest.contains("--plane") {
            let node = project.addObject(kind == .video ? .videoPlane : .imagePlane, name: asset.name, asset: asset.id)
            project.updateObject(node) { $0.transform.position = Vec3(0, 1.2, -2.5) }
        }
        if rest.contains("--background") { project.scene.background.asset = asset.id }
        try ProjectStore.save(project, to: projectURL)
        out("imported \(asset.name) as \(asset.id) (\(asset.bytes) bytes, sha256 \(asset.sha256.prefix(12))…)")
    } catch { fail((error as? LocalizedError)?.errorDescription ?? "\(error)") }

case "export":
    guard pos.count >= 2 else { fail("usage: hcganim export <project.hcgstudio> <out.hcganim> [--created ISO8601] [--poster file.png]") }
    let created = option(rest, "--created").flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
    do {
        let projectURL = url(pos[0])
        let project = try ProjectStore.open(projectURL)
        let pre = PackageExporter.preflight(project, projectFolder: projectURL)
        for r in pre.reports { out("\(r.status.symbol) \(r.target.rawValue): \(r.notes.joined(separator: " "))") }
        let poster = try option(rest, "--poster").map { try Data(contentsOf: url($0)) }
        let (pkg, updated) = try PackageExporter.export(project, projectFolder: projectURL, to: url(pos[1]),
                                                        posterPNG: poster, created: created)
        try ProjectStore.save(updated, to: projectURL)
        out("exported \(pkg.manifest.name) \(pkg.manifest.version) → \(pos[1])")
    } catch { fail((error as? LocalizedError)?.errorDescription ?? "\(error)") }

case "server":
    let sub = pos.first ?? "help"
    if sub == "help" {
        out("""
        hcganim server <command> [--url http://127.0.0.1:7600] [--token-file FILE] [--device local|<id>]
          health                                     /healthz (no token needed)
          roots | devices                            approved folders on --device | paired devices
          resolve <logicalName>                      e.g. animation/library
          browse <root> [dir]                        packages in a folder
          upload <package> <root> <dir> [--overwrite]
          download <root> <remote.hcganim> <library-folder> [--replace]
        The token file holds the local admin token (`hcg-agent admin-url`); keep it readable only by you.
        """)
        exit(0)
    }
    let base = URL(string: option(rest, "--url") ?? ProcessInfo.processInfo.environment["HCG_SERVER_URL"] ?? "http://127.0.0.1:7600")!
    let device = option(rest, "--device") ?? "local"
    var token = "-"
    if sub != "health" {
        guard let tf = option(rest, "--token-file") ?? ProcessInfo.processInfo.environment["HCG_SERVER_TOKEN_FILE"],
              let t = try? String(contentsOf: url(tf), encoding: .utf8) else {
            fail("--token-file (or HCG_SERVER_TOKEN_FILE) is required and must be readable")
        }
        token = t
    }
    let client: HCGServerClient
    do { client = try HCGServerClient(baseURL: base, token: token, device: device) } catch { fail("\(error)") }
    let a = Array(pos.dropFirst())
    switch sub {
    case "health":
        let h = run { try await client.health() }
        out("\(h.status) api \(h.apiVersion) agent \(h.agentVersion)")
    case "roots":
        for r in run({ try await client.roots() }) {
            out("\(r.id)\t\(r.name)\t\(r.logicalName ?? "-")\t\(r.readOnly == true ? "read-only" : "read-write")")
        }
    case "devices":
        for d in run({ try await client.devices() }) { out("\(d.deviceId)\t\(d.name)\t\(d.state ?? "")") }
    case "resolve":
        guard let n = a.first else { fail("usage: resolve <logicalName>") }
        if let r = run({ try await client.resolve(logicalName: n) }) { out("\(r.id)\t\(r.name)") } else { fail("no approved folder named \(n)") }
    case "browse":
        guard let root = a.first else { fail("usage: browse <root> [dir]") }
        for p in run({ try await client.browsePackages(root: root, directory: a.count > 1 ? a[1] : "") }) {
            if let m = p.manifest { out("\(p.path)\t\(m.name)\t\(m.version)\t\(m.id)\t\(m.totalBytes) bytes") }
            else { out("\(p.path)\t(unavailable: \(p.problem ?? "?"))") }
        }
    case "upload":
        guard a.count >= 3 else { fail("usage: upload <package> <root> <dir> [--overwrite]") }
        let remote = run { try await client.uploadPackage(folder: url(a[0]), root: a[1], directory: a[2],
                                                          overwrite: rest.contains("--overwrite")) }
        out("uploaded → \(remote) (every file committed with a verified SHA-256)")
    case "download":
        guard a.count >= 3 else { fail("usage: download <root> <remote.hcganim> <library-folder> [--replace]") }
        let pkg = run { try await client.downloadPackage(root: a[0], packagePath: a[1], into: url(a[2]),
                                                         replace: rest.contains("--replace")) }
        out("downloaded and verified \(pkg.manifest.name) \(pkg.manifest.version) → \(pkg.folder.path)")
    default:
        fail("unknown server command \(sub)")
    }

default:
    fail("unknown command \(cmd)")
}
