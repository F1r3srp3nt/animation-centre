import Foundation
import XCTest
import HCGAnimationFormat
@testable import HCGServerTransfer

final class ServerTransferTests: XCTestCase {
    func testOnlyLoopbackAdminAPI() {
        for ok in ["http://127.0.0.1:7600", "http://localhost:17000", "http://[::1]:7600"] {
            XCTAssertNoThrow(try HCGServerClient(baseURL: URL(string: ok)!, token: "t"), ok)
        }
        for bad in ["https://127.0.0.1:7600", "http://192.168.1.5:7600", "http://example.com", "http://user@127.0.0.1:7600",
                    "http://127.0.0.1:7600/?x=1"] {
            XCTAssertThrowsError(try HCGServerClient(baseURL: URL(string: bad)!, token: "t"), bad) {
                XCTAssertEqual(($0 as? HCGServerError)?.code, "not_loopback")
            }
        }
        XCTAssertThrowsError(try HCGServerClient(token: "  "))
        XCTAssertThrowsError(try HCGServerClient(token: "a b"))
        XCTAssertThrowsError(try HCGServerClient(token: "t", device: "../x"))
    }

    func testQueryEncodingMatchesGoParsing() throws {
        let c = try HCGServerClient(token: "t")
        let u = c.files("/list", ["root": "root_1", "path": "packages/A+B C&D.hcganim"])
        XCTAssertEqual(u.absoluteString,
                       "http://127.0.0.1:7600/api/v1/devices/local/files/list?path=packages/A%2BB%20C%26D.hcganim&root=root_1")
    }

    func testRemoteFolderName() {
        let m = PackageManifest(id: UUID().uuidString, version: "1.2.3", name: "Orbit ⭐ / Launch: v2", created: "",
                                generator: Generator(app: "t", version: "1"), entry: "s", poster: nil, assets: [],
                                playback: PlaybackSpec(duration: 1), controls: ControlsSpec(),
                                requires: Requirements(features: [], targets: []))
        let n = HCGServerClient.remoteFolderName(for: m)
        XCTAssertEqual(n, "Orbit-Launch-v2-1.2.3.hcganim")
        XCTAssertTrue(PackagePath.isSafe(n))
    }

    func testUnreachableServerIsAClearError() async {
        let c = try! HCGServerClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "t")
        do { _ = try await c.roots(); XCTFail("expected an error") } catch {
            XCTAssertEqual((error as? HCGServerError)?.code, "transport")
        }
    }
}
