// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Pressure", platforms: [.macOS(.v14)], products: [
    .executable(name: "PressureProbe", targets: ["PressureProbe"])
], targets: [
    .target(name: "CPressure", publicHeadersPath: "include"),
    .target(name: "PressureCore", dependencies: ["CPressure"]),
    .target(name: "PressureUI", dependencies: ["PressureCore"]),
    .executableTarget(name: "PressureProbe", dependencies: ["PressureCore"]),
    .testTarget(name: "PressureCoreTests", dependencies: ["PressureCore", "PressureUI"])
])
