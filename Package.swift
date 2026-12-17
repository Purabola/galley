// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Galley",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AsciiCore", targets: ["AsciiCore"]),
        .executable(name: "galley-render", targets: ["galley-render"]),
        .executable(name: "Galley", targets: ["Galley"]),
        .executable(name: "GalleyAgent", targets: ["GalleyAgent"]),
    ],
    targets: [
        .target(name: "AsciiCore", swiftSettings: [
            .unsafeFlags(["-enforce-exclusivity=unchecked"], .when(configuration: .release)),
        ]),
        .executableTarget(name: "galley-render", dependencies: ["AsciiCore"]),
        .executableTarget(name: "Galley", dependencies: ["AsciiCore"]),
        .executableTarget(name: "GalleyAgent", dependencies: ["AsciiCore"]),
        .executableTarget(name: "wild-check", dependencies: ["AsciiCore"]),
    ]
)
