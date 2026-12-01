// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ciel",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Ciel", targets: ["Ciel"]),
        .executable(name: "CielBenchmarks", targets: ["CielBenchmarks"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ordo-one/FuzzyMatch.git", exact: "1.4.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "CielCore", dependencies: [.product(name: "FuzzyMatch", package: "FuzzyMatch")]),
        .target(
            name: "CielApp", dependencies: ["CielCore", "CTranscribe", "llama", "Sparkle"],
            path: "Sources/Ciel"),
        .executableTarget(name: "Ciel", dependencies: ["CielApp"], path: "Sources/CielMain"),
        .executableTarget(name: "CielBenchmarks", dependencies: ["CielCore"]),
        .testTarget(name: "CielCoreTests", dependencies: ["CielCore"]),
        .binaryTarget(
            name: "CTranscribe",
            url:
                "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.4.1/TranscribeCpp.xcframework.zip",
            checksum: "fb5646e564036a6c49659e3efcf72eb567af20da31b8569045c9a08181d35126"),
        .binaryTarget(
            name: "llama",
            url:
                "https://github.com/ggml-org/llama.cpp/releases/download/b12897/llama-b12897-xcframework.zip",
            checksum: "9982b1e4aff325a618e05c172af3248151243d4a914e671389dea0ef3e4a3669"),
        .testTarget(name: "CielAppTests", dependencies: ["CielApp", "CielCore"]),
    ],
    swiftLanguageModes: [.v6]
)
