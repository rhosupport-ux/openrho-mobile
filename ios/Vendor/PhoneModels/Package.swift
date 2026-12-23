// swift-tools-version: 6.3
// Models that run on the phone itself. Names no app, holds no screens, knows no account: the app hands in the
// permission check, the tools, the folder for shared model files, and the answer to "may this tool run?".
import PackageDescription

let package = Package(
  name: "PhoneModels",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [
    .library(name: "PhoneModels", targets: ["PhoneModels"]),
    // Measuring only: the spike app and the Mac command use it, no app ships it.
    .library(name: "PhoneModelsBench", targets: ["PhoneModelsBench"]),
  ],
  dependencies: [
    .package(url: "https://github.com/huggingface/AnyLanguageModel", exact: "1.5.2", traits: ["Llama"]),
  ],
  targets: [
    .target(name: "PhoneModels", dependencies: [.product(name: "AnyLanguageModel", package: "AnyLanguageModel")]),
    .target(name: "PhoneModelsBench", dependencies: ["PhoneModels"], resources: [.copy("Fixtures/asks.json")]),
    .executableTarget(name: "phone-bench", dependencies: ["PhoneModelsBench"]),
    .testTarget(name: "PhoneModelsTests", dependencies: ["PhoneModels"]),
  ]
)
