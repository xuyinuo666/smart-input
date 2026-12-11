// swift-tools-version: 5.8
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
  name: "HamsterSkinEngine",
  platforms: [
    .iOS(.v15),
    .macOS(.v13),
  ],
  products: [
    .library(
      name: "HamsterSkinEngineCore",
      targets: ["HamsterSkinEngineCore"]
    ),
    .library(
      name: "HamsterSkinEngineUI",
      targets: ["HamsterSkinEngineUI"]
    ),
    .library(
      name: "HamsterSkinEngine",
      targets: ["HamsterSkinEngineCore", "HamsterSkinEngineUI"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
  ],
  targets: [
    .target(
      name: "HamsterSkinEngineCore",
      dependencies: [
        "Yams",
        "ZIPFoundation",
      ],
      path: "Sources/HamsterSkinEngineCore"
    ),
    .target(
      name: "HamsterSkinEngineUI",
      dependencies: [
        "HamsterSkinEngineCore",
      ],
      path: "Sources/HamsterSkinEngineUI"
    ),
    .testTarget(
      name: "HamsterSkinEngineCoreTests",
      dependencies: [
        "HamsterSkinEngineCore",
        "HamsterSkinEngineUI",
      ],
      path: "Tests/HamsterSkinEngineCoreTests"
    ),
  ]
)
