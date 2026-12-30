// swift-tools-version: 6.0
import PackageDescription

// The parts of Arlowe that stand on their own, one module each. A local package: Arlowe.xcodeproj builds it with the
// app and the `arlowe` command, and each module says here what it may depend on.
let package = Package(
    name: "ArloweModules",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "ArloweContracts", targets: ["ArloweContracts"]),
        .library(name: "ArloweCore", targets: ["ArloweCore"]),
        .library(name: "ArloweAudio", targets: ["ArloweAudio"]),
    ],
    targets: [
        // What the app and its clients agree on: the API's JSON types, and the client that speaks it over the socket.
        // Depends on nothing else of Arlowe's.
        .target(name: "ArloweContracts"),
        // What the app does, decides and remembers: `AppModel` with the actions every way into the app shares, the rules
        // and settings, and which routes should run. It reaches devices, apps, taps, permissions, the volume keys and
        // settings.json only through its own protocols (`DeviceMonitor`, `AudioBackend`, `SettingsStorage`, …), so
        // there's no CoreAudio, UI, HTTP or file code here. From the contracts it uses the two setting types the API and settings.json share.
        .target(name: "ArloweCore", dependencies: ["ArloweContracts"]),
        // The core's audio protocols on the real thing, CoreAudio: watching devices and apps, device volumes, and the
        // taps that play a route. The app only creates these; what they do is decided in the core.
        .target(name: "ArloweAudio", dependencies: ["ArloweCore"]),
    ]
)
