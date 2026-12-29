// swift-tools-version: 6.0
import PackageDescription

let modules: [Target] = [
    .executableTarget(name: "Yodaka", dependencies: ["Interaction", "Keyboard"], path: "src/App"),
    .target(name: "Interaction", dependencies: ["Targeting", "Scrolling", "Keyboard", "DisplayClock"], path: "src/Interaction"),
    .target(name: "Targeting", dependencies: ["WindowAccess"], path: "src/Targeting"),
    .target(name: "Scrolling", dependencies: ["WindowAccess", "DisplayClock"], path: "src/Scrolling"),
    .target(name: "WindowAccess", path: "src/WindowAccess"),
    .target(name: "Keyboard", path: "src/Keyboard"),
    .target(name: "DisplayClock", path: "src/DisplayClock"),
]

for module in modules {
    module.plugins = ["ModuleRules"]
    module.swiftSettings = [
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
    ]
}

let package = Package(
    name: "Yodaka",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "yodaka", targets: ["Yodaka"])],
    targets: modules + [
        .testTarget(name: "YodakaTests", dependencies: modules.map { .target(name: $0.name) }, path: "Tests"),
        .plugin(name: "ModuleRules", capability: .buildTool()),
    ],
    swiftLanguageModes: [.v5]
)
