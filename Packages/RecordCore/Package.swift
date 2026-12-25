// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecordCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RecordCore", targets: ["RecordCore"])
    ],
    targets: [
        .target(name: "RecordCore"),
        .testTarget(name: "RecordCoreTests", dependencies: ["RecordCore"])
    ]
)
