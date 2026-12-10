// swift-tools-version: 5.8
// Offline next-word prediction, inline preedit processing, and Rime octagram grammar management.

import PackageDescription

let package = Package(
  name: "HamsterPrediction",
  platforms: [
    .iOS(.v15),
    .macOS(.v13),
  ],
  products: [
    .library(
      name: "HamsterPredictionCore",
      targets: ["HamsterPredictionCore"]
    ),
  ],
  targets: [
    .target(
      name: "HamsterPredictionCore",
      path: "Sources/HamsterPredictionCore",
      linkerSettings: [
        .linkedLibrary("sqlite3"),
      ]
    ),
    .testTarget(
      name: "HamsterPredictionCoreTests",
      dependencies: ["HamsterPredictionCore"],
      path: "Tests/HamsterPredictionCoreTests"
    ),
  ]
)
