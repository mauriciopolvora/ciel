// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LintWrappers",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "lint-wrappers", targets: ["LintWrappers"])],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "602.0.0")
    ],
    targets: [
        .target(
            name: "WrapperLint",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]),
        .executableTarget(name: "LintWrappers", dependencies: ["WrapperLint"]),
        .testTarget(name: "WrapperLintTests", dependencies: ["WrapperLint"]),
    ],
    swiftLanguageModes: [.v6]
)
