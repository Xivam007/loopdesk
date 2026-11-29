// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Loopdesk",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Loopdesk",
            path: "Sources/Loopdesk",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
