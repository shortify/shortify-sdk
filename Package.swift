// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Shortify",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "Shortify", targets: ["Shortify"])],
    targets: [
        .target(name: "Shortify", path: "swift/Sources/Shortify"),
        .testTarget(name: "ShortifyTests", dependencies: ["Shortify"], path: "swift/Tests/ShortifyTests")
    ]
)
