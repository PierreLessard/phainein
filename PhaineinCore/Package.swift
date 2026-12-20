// swift-tools-version: 6.0
// PhaineinCore: the browser's non-UI logic. Foundation only, no WebKit or UIKit,
// so it builds and tests on macOS, iOS and Linux alike.
import PackageDescription

let package = Package(
    name: "PhaineinCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PhaineinCore", targets: ["PhaineinCore"]),
        .executable(name: "phainein-rules", targets: ["phainein-rules"]),
    ],
    targets: [
        .target(name: "PhaineinCore"),
        // Command-line front end for the rule compiler: compile a filter list on a
        // desktop, measure it, and diff the output without touching the phone.
        .executableTarget(name: "phainein-rules", dependencies: ["PhaineinCore"]),
        .testTarget(name: "PhaineinCoreTests", dependencies: ["PhaineinCore"]),
    ]
)
