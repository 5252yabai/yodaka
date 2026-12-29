import Foundation
import PackagePlugin

@main
struct ModuleRules: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let module = target as? SwiftSourceModuleTarget else { return [] }
        let bin = try context.tool(named: "swiftc").url.deletingLastPathComponent()
        let host = bin.deletingLastPathComponent().appending(path: "lib/swift/host")
        let script = context.package.directoryURL.appending(path: "scripts/check-module.swift")
        let sources = module.sourceFiles(withSuffix: "swift").map(\.url)
        let output = context.pluginWorkDirectoryURL.appending(path: "ModuleRules.swift")
        let dependencies = module.dependencies.compactMap { dependency -> String? in
            if case .target(let target) = dependency { return target.name }
            return nil
        }
        return [.buildCommand(
            displayName: "Check module boundaries · \(module.name)",
            executable: bin.appending(path: "swift"),
            arguments: ["-I", host.path, "-L", host.path, script.path, module.name,
                        dependencies.joined(separator: ","), output.path] + sources.map(\.path),
            inputFiles: [script, context.package.directoryURL.appending(path: "Package.swift")] + sources,
            outputFiles: [output]
        )]
    }
}
