// swift-tools-version:5.9
//
// HCG Embed Demo — a small HCG application that embeds an animation package with HCGAnimationPlayer and starts it
// from a button. It shows the whole integration surface a host app needs: load (validated), declarative triggers,
// commands and parameters; no code from the package is ever run.
import PackageDescription

let package = Package(
    name: "HCGEmbedDemo",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "HCGEmbedDemo", targets: ["HCGEmbedDemo"])],
    dependencies: [.package(path: "../../Packages/HCGAnimationKit")],
    targets: [
        .executableTarget(
            name: "HCGEmbedDemo",
            dependencies: [
                .product(name: "HCGAnimationPlayer", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationFormat", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationEngine", package: "HCGAnimationKit"),
                .product(name: "HCGAnimationPack", package: "HCGAnimationKit"),
            ],
            path: "Sources/HCGEmbedDemo"
        ),
    ]
)
