// swift-tools-version: 5.10
import PackageDescription

// Règles, modèles, accès à Base44 et file de pointage, sans interface : testables sur Mac ou Linux avec `swift test`.
let package = Package(
    name: "DiffusionCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DiffusionCore", targets: ["DiffusionCore"])],
    targets: [
        .target(name: "DiffusionCore"),
        .testTarget(name: "DiffusionCoreTests", dependencies: ["DiffusionCore"], resources: [.copy("Ressources")]),
    ]
)
