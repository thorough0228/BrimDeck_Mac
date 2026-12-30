// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacDeck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacDeck", targets: ["MacDeck"])],
    targets: [.executableTarget(name: "MacDeck")],
    swiftLanguageModes: [.v5]
)
