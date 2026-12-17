// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnapperVault",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SnapperVault", targets: ["SnapperVault"])
    ],
    targets: [
        .executableTarget(
            name: "SnapperVault",
            path: "Sources/SnapperVault",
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
