// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Refine",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "RefineMacApp", targets: ["RefineMacApp"]),
    ],
    dependencies: [
        .package(path: "Packages/RefineCore"),
        .package(path: "Packages/RefineStorage"),
        .package(path: "Packages/RefineMacSystem"),
    ],
    targets: [
        .executableTarget(
            name: "RefineMacApp",
            dependencies: [
                .product(name: "RefineCore", package: "RefineCore"),
                .product(name: "RefineStorage", package: "RefineStorage"),
                .product(name: "RefineMacSystem", package: "RefineMacSystem"),
            ],
            path: "RefineMacApp",
            exclude: ["Resources"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
