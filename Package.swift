// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Blueprint",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Blueprint", targets: ["Blueprint"])],
    targets: [.executableTarget(name: "Blueprint", swiftSettings: [.swiftLanguageMode(.v5)])]
)
