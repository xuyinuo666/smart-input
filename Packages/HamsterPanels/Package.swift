// swift-tools-version: 5.8
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
  name: "HamsterPanels",
  defaultLocalization: "zh-Hans",
  platforms: [
    .iOS(.v15),
    .macOS(.v13),
  ],
  products: [
    .library(
      name: "HamsterPanelsCore",
      targets: ["HamsterPanelsCore"]),
    .library(
      name: "HamsterPanelsUI",
      targets: ["HamsterPanelsUI"]),
  ],
  targets: [
    .target(
      name: "HamsterPanelsCore",
      dependencies: [],
      path: "Sources/HamsterPanelsCore",
      linkerSettings: [
        .linkedLibrary("sqlite3"),
      ]),
    .target(
      name: "HamsterPanelsUI",
      dependencies: [
        "HamsterPanelsCore",
      ],
      path: "Sources/HamsterPanelsUI"),
    .testTarget(
      name: "HamsterPanelsCoreTests",
      dependencies: [
        "HamsterPanelsCore",
        "HamsterPanelsUI",
      ],
      path: "Tests/HamsterPanelsCoreTests"),
  ])
