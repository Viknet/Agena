// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgenaCore",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "AgenaCore", targets: ["AgenaCore"])],
    targets: [
        .target(name: "AgenaCore"),
        .testTarget(name: "AgenaCoreTests", dependencies: ["AgenaCore"]),
    ]
)
