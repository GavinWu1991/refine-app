// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "RefineCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "RefineCore", targets: ["RefineCore"]),
        .executable(name: "RefineCoreChecks", targets: ["RefineCoreChecks"]),
    ],
    targets: [
        .target(name: "RefineCore"),
        .executableTarget(name: "RefineCoreChecks", dependencies: ["RefineCore"], path: "Checks"),
    ],
    swiftLanguageModes: [.v6]
)
