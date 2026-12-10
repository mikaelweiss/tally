// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TallyCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "TallyCore", targets: ["TallyCore"]),
        .library(name: "TallyUI", targets: ["TallyUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "TallyCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            resources: [.copy("Resources/tally-mark.svg")]
        ),
        .target(
            name: "TallyUI",
            dependencies: ["TallyCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "TallyCoreTests",
            dependencies: ["TallyCore", "TallyUI"]
        ),
    ]
)
