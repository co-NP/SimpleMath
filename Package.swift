// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SimpleMath",
    platforms: [.macOS("15.0")],
    targets: [
        .executableTarget(
            name: "SimpleMath",
            path: "Sources/SimpleMath",
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]
        )
    ]
)
