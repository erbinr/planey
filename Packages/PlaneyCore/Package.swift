// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PlaneyCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PlaneyCore", targets: ["PlaneyCore"])],
    targets: [
        .target(name: "PlaneyCore", resources: [.process("Resources")]),
        .testTarget(name: "PlaneyCoreTests", dependencies: ["PlaneyCore"]),
    ]
)
