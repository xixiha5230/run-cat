// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RunCat",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "RunCat",
            path: "Sources/RunCat",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("WebKit")
            ]
        )
    ]
)
