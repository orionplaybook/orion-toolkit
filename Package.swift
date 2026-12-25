// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OrionToolkit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "OrionKit", targets: ["OrionKit"]),
        .executable(name: "OrionToolkit", targets: ["OrionToolkit"]),
    ],
    targets: [
        // Everything that is not UI: the catalog, manifests, discovery, the ctl runner.
        .target(name: "OrionKit"),
        // The SwiftUI app. scripts/build-app.sh wraps it into "Orion Playbook Toolkit.app".
        .executableTarget(name: "OrionToolkit", dependencies: ["OrionKit"]),
        .testTarget(name: "OrionKitTests", dependencies: ["OrionKit"]),
        .testTarget(name: "OrionToolkitTests", dependencies: ["OrionToolkit", "OrionKit"]),
    ]
)
