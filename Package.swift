// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Strata",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Strata",
            path: "Sources/Strata"
        ),
        .testTarget(
            name: "StrataTests",
            dependencies: ["Strata"],
            path: "Tests/StrataTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
