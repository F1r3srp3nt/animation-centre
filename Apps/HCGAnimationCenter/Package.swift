// swift-tools-version:5.9
//
// Animation Center - macOS (formerly "HCG Animation Center for Mac") — the video-pack editor (editor, library, catalog) and the desktop player with its menu bar
// control. SwiftUI for the interface; AppKit + AVFoundation for playback (HCGPackPlayer). The pack format itself is
// HCGAnimationPack, which has no UI dependencies.
//
// Build the .app with scripts/build-app.sh (repository root).
import PackageDescription

let package = Package(
    name: "HCGAnimationCenter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HCGAnimationCenter", targets: ["HCGAnimationCenter"]),
    ],
    dependencies: [
        .package(path: "../../Packages/HCGAnimationKit"),
    ],
    targets: [
        .executableTarget(
            name: "HCGAnimationCenter",
            dependencies: [
                .product(name: "HCGAnimationPack", package: "HCGAnimationKit"),
                .product(name: "HCGPackPlayer", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationFormat", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationEngine", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationPlayer", package: "HCGAnimationKit"),
            ],
            path: "Sources/HCGAnimationCenter"
        ),
    ]
)
