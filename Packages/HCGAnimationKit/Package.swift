// swift-tools-version:5.9
//
// HCGAnimationKit — Hakmi Capital Group
//
//   HCGBackgroundCore  the C rules shared with the iOS project (vendored unmodified; see Vendor/VENDORED.md)
//   HCGAnimationPack   the portable animation pack + background preset v1 + catalog. Foundation only:
//                      no SwiftUI, no AppKit, no UIKit, no AVFoundation. Builds and tests on Linux.
//   HCGPackPlayer      the macOS renderer (AppKit + AVFoundation) used by the studio, the desktop player
//                      and any HCG Mac app that bundles a pack. Compiles to an empty module elsewhere.
//
//   Animation package v1 (`.hcganim`, 3D scenes + media + declarative controls) — Animation Studio ⭐ and
//   Animation Center - macOS:
//   HCGAnimationFormat  manifest, scene document, validation, writer, target compatibility. Foundation only.
//   HCGAnimationEngine  timeline evaluation + playback/control state machine. Foundation only, no renderer.
//   HCGStudioCore       Animation Studio's project model, editing operations and exporter. Foundation only.
//   HCGServerTransfer   HCG Server file API client (verified upload/download of packages). Foundation only.
//   HCGAnimationPlayer  the embeddable player/SDK: SceneKit adapter (macOS + iOS) and the video adapter (macOS,
//                       HCGPackPlayer). Compiles to an empty module where SceneKit is missing (Linux).
//   hcganim             command-line tool for packages, projects and HCG Server transfers.
import PackageDescription

let package = Package(
    name: "HCGAnimationKit",
    platforms: [.macOS(.v14), .iOS(.v15)],
    products: [
        .library(name: "HCGBackgroundCore", targets: ["HCGBackgroundCore"]),
        .library(name: "HCGAnimationPack", targets: ["HCGAnimationPack"]),
        .library(name: "HCGPackPlayer", targets: ["HCGPackPlayer"]),
        .executable(name: "hcgpack", targets: ["hcgpack"]),
        .library(name: "HCGAnimationFormat", targets: ["HCGAnimationFormat"]),
        .library(name: "HCGAnimationEngine", targets: ["HCGAnimationEngine"]),
        .library(name: "HCGStudioCore", targets: ["HCGStudioCore"]),
        .library(name: "HCGServerTransfer", targets: ["HCGServerTransfer"]),
        .library(name: "HCGAnimationPlayer", targets: ["HCGAnimationPlayer"]),
        .executable(name: "hcganim", targets: ["hcganim"]),
    ],
    targets: [
        .target(name: "HCGBackgroundCore", path: "Sources/HCGBackgroundCore", publicHeadersPath: "include",
                linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))]),
        .target(name: "HCGAnimationPack", dependencies: ["HCGBackgroundCore"], path: "Sources/HCGAnimationPack"),
        .target(
            name: "HCGPackPlayer",
            dependencies: ["HCGAnimationPack", "HCGBackgroundCore"],
            path: "Sources/HCGPackPlayer",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("AVFoundation", .when(platforms: [.macOS])),
                .linkedFramework("QuartzCore", .when(platforms: [.macOS])),
            ]
        ),
        .executableTarget(name: "hcgpack", dependencies: ["HCGAnimationPack"], path: "Sources/hcgpack"),
        .target(name: "HCGAnimationFormat", dependencies: ["HCGAnimationPack"], path: "Sources/HCGAnimationFormat"),
        .target(name: "HCGAnimationEngine", dependencies: ["HCGAnimationFormat", "HCGAnimationPack"],
                path: "Sources/HCGAnimationEngine"),
        .target(name: "HCGStudioCore", dependencies: ["HCGAnimationFormat", "HCGAnimationEngine", "HCGAnimationPack"],
                path: "Sources/HCGStudioCore"),
        .target(name: "HCGServerTransfer", dependencies: ["HCGAnimationFormat", "HCGAnimationPack"],
                path: "Sources/HCGServerTransfer"),
        .target(
            name: "HCGAnimationPlayer",
            dependencies: ["HCGAnimationFormat", "HCGAnimationEngine", "HCGAnimationPack",
                           .target(name: "HCGPackPlayer", condition: .when(platforms: [.macOS]))],
            path: "Sources/HCGAnimationPlayer",
            linkerSettings: [
                .linkedFramework("SceneKit", .when(platforms: [.macOS, .iOS])),
                .linkedFramework("AVFoundation", .when(platforms: [.macOS, .iOS])),
            ]
        ),
        .executableTarget(name: "hcganim",
                          dependencies: ["HCGAnimationFormat", "HCGAnimationEngine", "HCGStudioCore", "HCGServerTransfer"],
                          path: "Sources/hcganim"),
        .testTarget(
            name: "HCGAnimationEngineTests",
            dependencies: ["HCGAnimationFormat", "HCGAnimationEngine", "HCGStudioCore", "HCGServerTransfer", "HCGAnimationPack"],
            path: "Tests/HCGAnimationEngineTests"
        ),
        .testTarget(
            name: "HCGAnimationPackTests",
            dependencies: ["HCGAnimationPack", "HCGBackgroundCore"],
            path: "Tests/HCGAnimationPackTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
