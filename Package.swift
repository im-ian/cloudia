// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "cloudia",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Cloudia",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", Context.packageDirectory + "/Support/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "CloudiaTests", dependencies: ["Cloudia"]),
    ]
)
