// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "Tomm",
    platforms: [.macOS(.v13)],
    dependencies: [
        // Auto-updates (appcast + EdDSA-signed archives); embedded by build-app.sh into Contents/Frameworks
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Tomm",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Tomm",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
