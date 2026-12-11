// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MyGrammar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MyGrammar", targets: ["MyGrammar"])
    ],
    targets: [
        .executableTarget(
            name: "MyGrammar",
            path: "Sources/MyGrammar",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "MyGrammarTests",
            dependencies: ["MyGrammar"],
            path: "Tests/MyGrammarTests"
        )
    ]
)
