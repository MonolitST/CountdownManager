// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CountdownManager",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "CountdownManager", targets: ["CountdownManager"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.2"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(name: "CountdownCore", dependencies: ["ZIPFoundation"], resources: [.process("Resources")]),
        .target(
            name: "CountdownManagerUI",
            dependencies: ["CountdownCore", .product(name: "Sparkle", package: "Sparkle"), "Yams"],
            path: "Sources/CountdownManager",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreLocation"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(
            name: "CountdownManager",
            dependencies: ["CountdownManagerUI"],
            path: "Sources/CountdownManagerApp"
        ),
        .executableTarget(name: "CoreChecks", dependencies: ["CountdownCore", "ZIPFoundation"], path: "Tests/CountdownCoreTests"),
        .executableTarget(
            name: "UIChecks",
            dependencies: ["CountdownCore", "CountdownManagerUI"],
            path: "Tests/CountdownManagerUITests"
        )
    ]
)
