// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnapVault",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SnapVault", targets: ["SnapVault"])
    ],
    targets: [
        .executableTarget(
            name: "SnapVault",
            path: "Sources/SnapVault",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ImageIO"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon")
            ]
        )
    ]
)
