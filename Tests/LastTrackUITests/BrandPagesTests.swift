import Foundation
import LastTrackCore
import Testing

// The banner and the social preview are drawn from HTML pages in Assets/src. They show a card that
// echoes the app's panel, so the words on it are the app's own, and they set their text in Inter
// alone.

/// The checkout's `Assets/src` folder, found from this file.
private let brandSources = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Assets", directoryHint: .isDirectory)
    .appending(path: "src", directoryHint: .isDirectory)

private let pageNames = ["banner.html", "social.html"]

private func source(_ name: String) throws -> String {
    try String(contentsOf: brandSources.appending(path: name), encoding: .utf8)
}

/// The sentence the two pages carry under the wordmark.
private let tagline = "Keeps your Mac awake while coding agents work, and can shut it down after the last one finishes."

@Test func bothPagesCarryTheSentence() throws {
    for name in pageNames {
        #expect(try source(name).contains(tagline), "\(name)")
    }
}

@Test func theCardUsesTheAppsWords() throws {
    let english = English()
    let words = [
        english.agentsAtWork(3),
        english.rowShutdown,
        english.waitingForYou,
    ]
    for name in pageNames {
        let page = try source(name)
        for word in words {
            #expect(page.contains(">\(word)<"), "\(name): \(word)")
        }
    }
}

@Test func theCardTimesAreTheAppsElapsedFormat() throws {
    let times = [3_840, 720, 180].map { ElapsedFormatter.string(seconds: TimeInterval($0)) }
    for name in pageNames {
        let page = try source(name)
        for time in times {
            #expect(page.contains(">\(time)<"), "\(name): \(time)")
        }
    }
}

@Test func noPageNamesARemovedFaceOrASystemFont() throws {
    let banned = ["Doto", "Barlow", "Michroma", "SF Pro", "-apple-system", "system-ui"]
    for name in pageNames + ["brand.css", "icon-sheet.html"] {
        let text = try source(name)
        for face in banned {
            #expect(!text.contains(face), "\(name): \(face)")
        }
    }
}
