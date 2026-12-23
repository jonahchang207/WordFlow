// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "WordFlow",
  platforms: [.macOS("27.0"), .iOS("27.0")],
  products: [.library(name: "WordFlowCore", targets: ["WordFlowCore"])],
  targets: [
    // Pure text and gesture logic: no UI, no system access, fully unit tested.
    .target(name: "WordFlowCore"),
    .executableTarget(
      name: "WordFlow",
      dependencies: ["WordFlowCore"],
      swiftSettings: [
        .defaultIsolation(MainActor.self),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .enableUpcomingFeature("InferIsolatedConformances"),
      ]),
    .testTarget(name: "WordFlowCoreTests", dependencies: ["WordFlowCore"]),
  ]
)
