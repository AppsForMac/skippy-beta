// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [.library(name: "SkippyCore", targets: ["SkippyCore"]), .executable(name: "SkippyCheck", targets: ["SkippyCheck"])]
var targets: [Target] = [
    .target(name: "SkippyCore", dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]),
    .executableTarget(name: "SkippyCheck", dependencies: ["SkippyCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
    .testTarget(name: "SkippyCoreTests", dependencies: ["SkippyCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")])
]
#if os(macOS)
products.append(.executable(name: "Skippy", targets: ["SkippyApp"]))
targets.append(.executableTarget(name: "SkippyApp", dependencies: ["SkippyCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")], resources: [.process("Resources")]))
targets.append(.testTarget(name: "SkippyAppTests", dependencies: ["SkippyApp", "SkippyCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")]))
#endif
let package = Package(name: "Skippy", platforms: [.macOS(.v14)], products: products,
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20")],
    targets: targets, swiftLanguageVersions: [.v5])
