// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JavaRun",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "JavaRun", targets: ["JavaRun"])
    ],
    targets: [
        .target(
            name: "JavaComCore",
            path: "Sources/JavaComCore"
        ),
        .executableTarget(
            name: "JavaRun",
            dependencies: ["JavaComCore"],
            path: "Sources/JavaRun"
        ),
        .testTarget(
            name: "JavaComCoreTests",
            dependencies: ["JavaComCore"],
            path: "Tests/JavaComCoreTests"
        )
    ]
)
