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

@Test func increasedContrastFollowsTheSystemSettingWhateverAppearanceIsHandedOver() throws {
    // A dynamic colour is handed a plain appearance even while Increase Contrast is on.
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        let appearance = try #require(NSAppearance(named: name))
        #expect(Tone.wantsIncreasedContrast(appearance) == NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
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

/// The WCAG contrast ratio of white on `color`, worked out here from the definition so the test
/// does not lean on the code it checks.
private func contrastWithWhite(_ color: (red: Double, green: Double, blue: Double)) -> Double {
    func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    return (1 + 0.05) / (luminance + 0.05)
}

@Test func theCautionFillCarriesWhiteTextAboveThreeToOneAndAtFourAndAHalfWithIncreasedContrast() throws {
    // The dynamic colour reads Increase Contrast from the system setting, which a test cannot set:
    // it must reach the target of whichever state the setting is in.
    let setting = Tone.wantsIncreasedContrast(try #require(NSAppearance(named: .aqua)))
    let target = setting ? 4.5 : 3.3
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        #expect(try contrastWithWhite(resolved(Tone.cautionFillColor, in: name)) >= target, "\(name.rawValue)")
    }
    // The rule itself, for both states of the setting, on the system orange of both appearances.
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        let appearance = try #require(NSAppearance(named: name))
        let orange = Tone.systemOrange(in: appearance)
        let base = (red: Double(orange.redComponent), green: Double(orange.greenComponent), blue: Double(orange.blueComponent))
        for (increased, floor) in [(false, 3.3), (true, 4.5)] {
            let fill = Tone.cautionFillRGB(base: base, increasedContrast: increased)
            #expect(contrastWithWhite(fill) >= floor, "\(name.rawValue), increased \(increased)")
            // Not darker than needed: within a few hundredths of the target.
            #expect(contrastWithWhite(fill) < floor + 0.05, "\(name.rawValue), increased \(increased)")
            #expect(fill.red > fill.green && fill.green > fill.blue, "still orange")
        }
    }
}

@Test func theFillRuleDarkensNothingThatAlreadyReadsAndMoreForAHigherTarget() {
    let white = (red: 1.0, green: 1.0, blue: 1.0)
    let dark = (red: 0.1, green: 0.1, blue: 0.1)
    let orange = (red: 1.0, green: 0.6, blue: 0.04)
    #expect(Tone.cautionFillDarkening(base: dark, contrast: 4.5) == 0)
    #expect(Tone.cautionFillDarkening(base: white, contrast: 3) > 0.3)
    let three = Tone.cautionFillDarkening(base: orange, contrast: 3)
    let four = Tone.cautionFillDarkening(base: orange, contrast: 4.5)
    #expect(three > 0 && four > three && four < 1)
    #expect(Tone.cautionFillContrast(increasedContrast: false) == 3.3)
    #expect(Tone.cautionFillContrast(increasedContrast: true) == 4.5)
}
