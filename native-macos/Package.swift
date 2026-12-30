// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AtelierNative",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AtelierNative", targets: ["AtelierNative"])
    ],
    targets: [
        .executableTarget(
            name: "AtelierNative",
            path: "Sources/AtelierNative"
        ),
        .testTarget(
            name: "AtelierNativeTests",
            dependencies: ["AtelierNative"],
            path: "Tests/AtelierNativeTests"
        )
    ]
)
