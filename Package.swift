// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Feeder",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Feeder", targets: ["Feeder"]),
        .library(name: "FeederCore", targets: ["FeederCore"]),
    ],
    targets: [
        .target(name: "FeederCore"),
        .executableTarget(name: "Feeder", dependencies: ["FeederCore"]),
        // Tests run as a plain executable: `swift run FeederChecks` (see README).
        // Command Line Tools ship no XCTest, and their Swift Testing runtime
        // does not discover tests built by the 6.3 compiler.
        .executableTarget(name: "FeederChecks", dependencies: ["FeederCore"], path: "Tests/FeederChecks"),
    ]
)
