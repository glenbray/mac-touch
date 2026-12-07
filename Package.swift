// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacTouch",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MacTouchCore", targets: ["MacTouchCore"]),
        .library(name: "MacTouchOutput", targets: ["MacTouchOutput"]),
        .library(name: "MacTouchInput", targets: ["MacTouchInput"]),
        .executable(name: "touch-recorder", targets: ["TouchRecorder"]),
        .executable(name: "touch-replay", targets: ["TouchReplay"]),
        .executable(name: "panel-simulator", targets: ["PanelSimulator"]),
        .executable(name: "mac-touch", targets: ["MacTouchApp"])
    ],
    targets: [
        .target(name: "MacTouchCore"),
        .target(name: "MacTouchOutput", dependencies: ["MacTouchCore"]),
        .target(name: "MacTouchInput", dependencies: ["MacTouchCore"]),
        .executableTarget(name: "TouchRecorder"),
        .executableTarget(name: "TouchReplay", dependencies: ["MacTouchCore"]),
        .executableTarget(name: "PanelSimulator", dependencies: ["MacTouchCore"], resources: [.process("Fixtures")]),
        .executableTarget(name: "MacTouchApp", dependencies: ["MacTouchCore", "MacTouchInput", "MacTouchOutput"]),
        .testTarget(name: "MacTouchCoreTests", dependencies: ["MacTouchCore"], resources: [.process("Fixtures")]),
        .testTarget(name: "MacTouchInputTests", dependencies: ["MacTouchInput", "MacTouchCore"]),
        .testTarget(name: "MacTouchOutputTests", dependencies: ["MacTouchOutput", "MacTouchCore"])
    ]
)
