// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LiveFrame",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LiveFrameCore", targets: ["LiveFrameCore"]),
        .executable(name: "LiveFrame", targets: ["LiveFrame"])
    ],
    targets: [
        .target(
            name: "LiveFrameCore",
            path: "Sources/LiveFrameCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Photos"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreImage"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ImageIO"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "LiveFrame",
            dependencies: ["LiveFrameCore"],
            path: "Sources/LiveFrameApp"
        ),
        .testTarget(
            name: "LiveFrameTests",
            dependencies: ["LiveFrameCore"],
            path: "Tests/LiveFrameTests"
        )
    ]
)
