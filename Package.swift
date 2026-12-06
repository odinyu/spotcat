// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Spotcat",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MetadataQueryBox", path: "Sources/MetadataQueryBox"),
        .executableTarget(
            name: "Spotcat",
            dependencies: ["MetadataQueryBox"],
            path: "Sources/Spotcat"
        )
    ]
)
