// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SonyHTControl",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8)],
    products: [
        .library(name: "SonyHTControl", targets: ["SonyHTControl"])
    ],
    targets: [
        .target(name: "SonyHTControl", path: "swift/Sources/SonyHTControl"),
        .testTarget(name: "SonyHTControlTests", dependencies: ["SonyHTControl"],
                    path: "swift/Tests/SonyHTControlTests")
    ]
)
