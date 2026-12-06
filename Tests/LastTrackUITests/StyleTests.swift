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

private func resolved(_ color: NSColor, in name: NSAppearance.Name) throws -> (red: Double, green: Double, blue: Double) {
    let appearance = try #require(NSAppearance(named: name))
    var components: (Double, Double, Double) = (0, 0, 0)
    appearance.performAsCurrentDrawingAppearance {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        components = (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
    }
    return (components.0, components.1, components.2)
}

@Test func theCautionOrangeIsDeeperInLightAndDeeperStillWithIncreasedContrast() {
    #expect(Tone.cautionDarkening(dark: true, increasedContrast: false) == 0)
    #expect(Tone.cautionDarkening(dark: true, increasedContrast: true) == 0)
    let light = Tone.cautionDarkening(dark: false, increasedContrast: false)
    let increased = Tone.cautionDarkening(dark: false, increasedContrast: true)
    #expect(light > 0)
    #expect(increased > light)
}

@Test func theCautionOrangeStaysOrangeInBothAppearances() throws {
    let system = try resolved(.systemOrange, in: .darkAqua)
    let dark = try resolved(Tone.cautionColor, in: .darkAqua)
    let light = try resolved(Tone.cautionColor, in: .aqua)
    // Dark keeps the system orange; Light is deeper, so small words stay readable on pale glass.
    #expect(abs(dark.red - system.red) < 0.001 && abs(dark.green - system.green) < 0.001)
    #expect(light.green < dark.green)
    for tone in [dark, light] {
        #expect(tone.red > tone.green && tone.green > tone.blue)
    }
}

@Test func theQuietFillTurnsOpaqueWithReduceTransparency() throws {
    let translucent = NSColor(Tone.quietFill(opaque: false)).usingColorSpace(.sRGB)
    let opaque = NSColor(Tone.quietFill(opaque: true)).usingColorSpace(.sRGB)
    #expect(try #require(opaque).alphaComponent == 1)
    #expect(try #require(translucent).alphaComponent < 1)
}
