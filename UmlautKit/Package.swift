// swift-tools-version: 6.2
import PackageDescription

// The decoders run on every key press; -Ounchecked in release and -O in debug keep them fast
// while developing too.
let hot: [SwiftSetting] = [
    .unsafeFlags(["-Ounchecked"], .when(configuration: .release)),
    .unsafeFlags(["-O"], .when(configuration: .debug)),
]

let package = Package(
    name: "UmlautKit",
    defaultLocalization: "de",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "UmlautKit", targets: ["UmlautLayout", "UmlautLanguage", "UmlautInput", "UmlautServices"]),
        .executable(name: "packc", targets: ["packc"]),
    ],
    targets: [
        .target(name: "UmlautLayout", swiftSettings: hot),
        .target(name: "UmlautLanguage", dependencies: ["UmlautLayout"], swiftSettings: hot),
        .target(name: "UmlautInput", dependencies: ["UmlautLayout", "UmlautLanguage", "UmlautServices"], swiftSettings: hot),
        .target(name: "UmlautServices", dependencies: ["UmlautLayout"]),
        .executableTarget(name: "packc", dependencies: ["UmlautLanguage"]),
        .executableTarget(name: "typebench", dependencies: ["UmlautInput"]),
        .testTarget(name: "UmlautLayoutTests", dependencies: ["UmlautLayout"]),
        .testTarget(name: "UmlautLanguageTests", dependencies: ["UmlautLanguage"]),
        .testTarget(name: "UmlautInputTests", dependencies: ["UmlautInput"]),
        .testTarget(name: "UmlautServicesTests", dependencies: ["UmlautServices"]),
    ]
)
