// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "shortify_flutter",
    platforms: [.iOS(.v13)],
    products: [.library(name: "shortify-flutter", targets: ["shortify_flutter"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [
        .target(name: "shortify_flutter",
                dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")],
                resources: [.process("PrivacyInfo.xcprivacy")])
    ]
)
