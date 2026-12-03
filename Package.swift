// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Refine",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "RefineMacApp", targets: ["RefineMacApp"]),
        .executable(name: "RefineAppChecks", targets: ["RefineAppChecks"]),
        .executable(name: "RefineTargetFixture", targets: ["RefineTargetFixture"]),
        .executable(name: "RefineSystemE2E", targets: ["RefineSystemE2E"]),
    ],
    dependencies: [
        .package(path: "Packages/RefineCore"),
        .package(path: "Packages/RefineStorage"),
        .package(path: "Packages/RefineMacSystem"),
    ],
    targets: [
        .target(
            name: "RefineMacAppLib",
            dependencies: [
                .product(name: "RefineCore", package: "RefineCore"),
                .product(name: "RefineStorage", package: "RefineStorage"),
                .product(name: "RefineMacSystem", package: "RefineMacSystem"),
            ],
            path: "RefineMacApp",
            exclude: ["Resources", "App/RefineApp.swift"]
        ),
        .executableTarget(
            name: "RefineMacApp",
            dependencies: ["RefineMacAppLib"],
            path: "Tools/RefineMacAppEntry"
        ),
        .executableTarget(
            name: "RefineAppChecks",
            dependencies: [
                "RefineMacAppLib",
                .product(name: "RefineCore", package: "RefineCore"),
                .product(name: "RefineStorage", package: "RefineStorage"),
                .product(name: "RefineMacSystem", package: "RefineMacSystem"),
            ],
            path: "Tools/RefineAppChecks"
        ),
        .executableTarget(
            name: "RefineTargetFixture",
            dependencies: [],
            path: "Tools/RefineTargetFixture"
        ),
        .executableTarget(
            name: "RefineSystemE2E",
            dependencies: [
                .product(name: "RefineCore", package: "RefineCore"),
                .product(name: "RefineMacSystem", package: "RefineMacSystem"),
            ],
            path: "Tools/RefineSystemE2E"
        ),
    ],
    swiftLanguageModes: [.v6]
)
