// swift-tools-version: 6.2
import PackageDescription

// The made-up day is in every build for development. What goes out has none of it.
let demo: [SwiftSetting] = [.define("DEMO", .when(configuration: .debug))]

let package = Package(
    name: "Starfen",
    platforms: [.macOS(.v26)],
    targets: [
        // What every client needs and no screen: the API, its objects, and the protocols under it.
        .target(name: "StarfenKit"),
        // The made-up world of `scenarios/`, for trying the app out and for tests.
        .target(name: "StarfenDemo", dependencies: ["StarfenKit"], swiftSettings: demo),
        .testTarget(name: "StarfenKitTests", dependencies: ["StarfenKit", "StarfenDemo"]),
    ]
)
