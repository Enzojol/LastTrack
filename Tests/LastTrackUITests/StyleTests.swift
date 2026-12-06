import AppKit
import Foundation
import SwiftUI
import Testing

@testable import LastTrackUI

/// The checkout's `Sources` folder, found from this file.
private let sourcesFolder = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Sources", directoryHint: .isDirectory)

/// The floor for text: nothing in the interface is set below 10 pt.
@Test func noFontIsSmallerThanTenPoints() throws {
    let folders = ["LastTrackUI", "LastTrackApp"].map { sourcesFolder.appending(path: $0) }
    let pattern = try Regex(#"(?:size|unitSize):\s*([0-9]+(?:\.[0-9]+)?)"#)
    for folder in folders {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            for match in text.matches(of: pattern) {
                let value = Double(text[match.output[1].range!]) ?? 0
                #expect(value >= 10, "\(name): size \(value)")
            }
        }
    }
}

/// Colours are named in `Tone` only: no view writes a hex or an RGB literal.
@Test func noViewNamesAColour() throws {
    for folderName in ["LastTrackUI", "LastTrackApp"] {
        let folder = sourcesFolder.appending(path: folderName)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            // The stage stands in for a wallpaper, never for the app's own colours.
            guard !["Style.swift", "Stage.swift"].contains(name) else { continue }
            let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            #expect(!text.contains("Color(hex"), "\(name)")
            #expect(!text.contains(".sRGB, red"), "\(name)")
        }
    }
}
