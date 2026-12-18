// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "overhear",
    platforms: [.macOS("14.4")],
    products: [
        .executable(name: "Overhear", targets: ["Overhear"]),
        .executable(name: "overhear-probe", targets: ["overhear-probe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", .upToNextMinor(from: "0.18.7")),
    ],
    targets: [
        .target(name: "OverhearCore"),
        .target(name: "OverhearAudio", dependencies: ["OverhearCore"]),
        .target(name: "OverhearASR", dependencies: [
            "OverhearCore",
            .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        .target(name: "OverhearApp", dependencies: ["OverhearCore", "OverhearAudio", "OverhearASR"]),
        .executableTarget(name: "Overhear", dependencies: ["OverhearApp"]),
        .executableTarget(name: "overhear-probe", dependencies: ["OverhearAudio", "OverhearASR"]),
        .testTarget(name: "OverhearCoreTests", dependencies: ["OverhearCore"]),
        .testTarget(name: "OverhearAudioTests", dependencies: ["OverhearAudio"]),
        .testTarget(name: "OverhearASRTests", dependencies: ["OverhearASR", "OverhearCore"]),
        .testTarget(name: "OverhearAppTests", dependencies: ["OverhearApp", "OverhearCore", "OverhearAudio", "OverhearASR"]),
    ]
)
