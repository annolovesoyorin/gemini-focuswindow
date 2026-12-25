// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FocusWindow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "FocusWindow", targets: ["FocusWindow"])
    ],
    targets: [
        .executableTarget(
            name: "FocusWindow",
            path: "Sources/FocusWindow",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
