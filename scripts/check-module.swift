import Foundation
import SwiftParser
import SwiftSyntax

let module = CommandLine.arguments[1]
let dependencies = Set(CommandLine.arguments[2].split(separator: ",").map(String.init))
let output = CommandLine.arguments[3]
let frameworks: [String: Set<String>] = [
    "Yodaka": ["AppKit", "Carbon", "Combine", "SwiftUI"],
    "Interaction": ["AppKit", "QuartzCore", "ScreenCaptureKit"],
    "Targeting": ["AppKit", "ScreenCaptureKit", "Vision"],
    "Scrolling": ["AppKit", "Carbon"],
    "WindowAccess": ["AppKit"],
    "DisplayClock": ["AppKit", "QuartzCore"],
]
let allowed = dependencies.union(frameworks[module, default: []]).union(["Foundation", "Swift"])

var failed = false

for path in CommandLine.arguments.dropFirst(4) {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    let tree = Parser.parse(source: source)
    let locations = SourceLocationConverter(fileName: path, tree: tree)

    func reject(_ token: TokenSyntax, _ reason: String) {
        let site = token.startLocation(converter: locations)
        print("\(path):\(site.line):\(site.column): error: \(reason)")
        failed = true
    }

    for token in tree.tokens(viewMode: .sourceAccurate) where token.tokenKind == .keyword(.import) {
        guard let entry = token.parent?.as(ImportDeclSyntax.self), let name = entry.path.first?.name else { continue }
        let imported = name.identifier?.name ?? name.text
        if !allowed.contains(imported) {
            reject(name, "[YDK001] \(module) cannot import \(imported). Allowed imports: \(allowed.sorted().joined(separator: ", ")).")
            continue
        }
        for marker in entry.attributes.tokens(viewMode: .sourceAccurate) where marker.tokenKind == .atSign {
            guard let attribute = marker.parent?.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self),
                  let key = attribute.name.identifier?.name, key == "testable" || key == "_exported" else { continue }
            reject(token, "[YDK002] \(module) cannot use @\(key) import. Use import \(imported).")
        }
        if dependencies.contains(imported), entry.modifiers.contains(where: { $0.name.text == "package" || $0.name.text == "public" }) {
            reject(token, "[YDK002] Keep \(imported) internal to \(module). Use import \(imported).")
        }
    }
}
if failed { exit(1) }
try "// Module rules passed.\n".write(toFile: output, atomically: true, encoding: .utf8)
