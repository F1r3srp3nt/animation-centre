// swift-tools-version:5.9
//
// Animation Studio ⭐ — Hakmi Capital Group
// The creation hub: projects, asset library, scene hierarchy, 3D viewport, inspector, keyframe timeline, export of
// versioned animation packages, and the HCG Server panel. SwiftUI + AppKit; rendering through HCGAnimationPlayer's
// SceneKit adapter; everything else (project model, edits, export, transfers) is the portable HCGAnimationKit code.
//
// Build the .app with scripts/build-mac-apps.sh (repository root).
import PackageDescription

let package = Package(
    name: "AnimationStudio",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AnimationStudio", targets: ["AnimationStudio"])],
    dependencies: [.package(path: "../../Packages/HCGAnimationKit")],
    targets: [
        .executableTarget(
            name: "AnimationStudio",
            dependencies: [
                .product(name: "HCGAnimationFormat", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationEngine", package: "HCGAnimationKit"),
                .product(name: "HCGStudioCore", package: "HCGAnimationKit"),
                .product(name: "HCGServerTransfer", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationPlayer", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationPack", package: "HCGAnimationKit"),
            ],
            path: "Sources/AnimationStudio"
        ),
    ]
)
