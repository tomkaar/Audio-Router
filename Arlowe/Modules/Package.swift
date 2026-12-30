// swift-tools-version: 6.0
import PackageDescription

// The parts of Arlowe that stand on their own, one module each. A local package: Arlowe.xcodeproj builds it with the
// app and the `arlowe` command, and each module says here what it may depend on.
let package = Package(
    name: "ArloweModules",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "ArloweContracts", targets: ["ArloweContracts"]),
    ],
    targets: [
        // What the app and its clients agree on: the API's JSON types, and the client that speaks it over the socket.
        // Depends on nothing else of Arlowe's.
        .target(name: "ArloweContracts"),
    ]
)
