// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PiypCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "PiypCore", targets: ["PiypCore"])],
    targets: [
        .target(name: "PiypCore"),
        .testTarget(name: "PiypCoreTests", dependencies: ["PiypCore"]),
    ]
)
