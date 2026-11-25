// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "RefineMacSystem",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "RefineMacSystem", targets: ["RefineMacSystem"]),
    ],
    dependencies: [
        .package(path: "../RefineCore"),
    ],
    targets: [
        .target(
            name: "RefineMacSystem",
            dependencies: [
                .product(name: "RefineCore", package: "RefineCore"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
