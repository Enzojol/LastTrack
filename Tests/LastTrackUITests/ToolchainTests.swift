import Foundation
import Testing

/// The checkout's `Sources` folder, found from this file.
private let sourcesFolder = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Sources", directoryHint: .isDirectory)

/// The package builds with the Command Line Tools alone. Their compiler carries the Observation
/// and Swift Testing macro plugins, but SwiftUI's (`@Entry`) and the previews' (`#Preview`,
/// `@Previewable`) ship only inside Xcode, so the sources use none of them.
@Test func noSourceUsesAMacroThatOnlyXcodeCarries() throws {
    let macros = ["@Entry", "#Preview", "@Previewable"]
    let files = try #require(FileManager.default.enumerator(at: sourcesFolder, includingPropertiesForKeys: nil))
    var checked = 0
    for case let file as URL in files where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        // Comments may name the macros; code may not.
        let code = text.split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        for macro in macros {
            #expect(!code.contains(macro), "\(file.lastPathComponent) uses \(macro)")
        }
        checked += 1
    }
    #expect(checked > 0)
}
