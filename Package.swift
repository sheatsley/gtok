// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "gtok",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "gtok", path: "Sources/gtok")
    ]
)
