// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "RefineStorage",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "RefineStorage", targets: ["RefineStorage"]),
        .executable(name: "RefineStorageChecks", targets: ["RefineStorageChecks"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
        .package(path: "../RefineCore"),
    ],
    targets: [
        .target(
            name: "RefineStorage",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "RefineCore", package: "RefineCore"),
            ]
        ),
        .executableTarget(
            name: "RefineStorageChecks",
            dependencies: [
                "RefineStorage",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "RefineCore", package: "RefineCore"),
            ],
            path: "Checks"
        ),
    ],
    swiftLanguageModes: [.v6]
)
