// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "filter",
    platforms: [
        .macOS(.v13)   // MenuBarExtra-era APIs, SMAppService, modern UserNotifications
    ],
    targets: [
        .executableTarget(
            name: "filter",
            path: "Sources/filter"
        ),
        .testTarget(
            name: "filterTests",
            dependencies: ["filter"],
            path: "Tests/filterTests"
        )
    ]
)
