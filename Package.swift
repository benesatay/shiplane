// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Shiplane",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Shiplane", path: "Sources/Shiplane"),
        .testTarget(
            name: "ShiplaneTests", dependencies: ["Shiplane"], path: "Tests/ShiplaneTests", resources: [.copy("Fixtures")]),
    ]
)
