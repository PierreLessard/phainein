// swift-tools-version: 6.0
// SheerCore: the browser's non-UI logic. Foundation only, no WebKit or UIKit,
// so it builds and tests on macOS, iOS and Linux alike.
import PackageDescription

let package = Package(
    name: "SheerCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SheerCore", targets: ["SheerCore"]),
        .executable(name: "sheer-rules", targets: ["sheer-rules"]),
    ],
    targets: [
        .target(name: "SheerCore"),
        // Command-line front end for the rule compiler: compile a filter list on a
        // desktop, measure it, and diff the output without touching the phone.
        .executableTarget(name: "sheer-rules", dependencies: ["SheerCore"]),
        .testTarget(name: "SheerCoreTests", dependencies: ["SheerCore"]),
    ]
)
