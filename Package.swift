// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SonyHTControl",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8)],
    products: [
        .library(name: "SonyHTControl", targets: ["SonyHTControl"]),
        .library(name: "SonyHTControlMusic", targets: ["SonyHTControlMusic"])
    ],
    targets: [
        .target(name: "SonyHTControl", path: "swift/Sources/SonyHTControl"),
        .target(name: "SonyHTControlMusic", dependencies: ["SonyHTControl"],
                path: "swift/Sources/SonyHTControlMusic", resources: [.copy("Music.applescript")]),
        .testTarget(name: "SonyHTControlTests", dependencies: ["SonyHTControl"],
                    path: "swift/Tests/SonyHTControlTests")
    ]
)
