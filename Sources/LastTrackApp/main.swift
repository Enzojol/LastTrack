import AppKit
import LastTrackCore
import LastTrackUI
import Foundation

// Flags handled before SwiftUI starts:
//   --render-preview <png path>   draw the popover from sample data off screen, then exit
//   --render-review <folder>      draw the review set (every state, both languages, both
//                                 appearances, the countdown panels, a motion strip, the menu-bar
//                                 glyphs, the Settings window, the clock-time chooser) off screen
//                                 into that folder, then exit
//   --capture-review <folder>     show a short list of states on screen, over a backdrop of our
//                                 own, and capture each with screencapture, real glass included;
//                                 needs a screen and Screen Recording permission (see CaptureMode)
//   --uninstall-cleanup [--keep-privilege]   used by scripts/uninstall.sh, see UninstallCleanup
//   --dry-run (or LASTTRACK_DRY_RUN=1)   every system action logs instead of acting
// The language is settled first, so the preview and the cleanup speak it too (see `Language`).
Language.bootstrap()
Typeface.registerBundledFonts()
let arguments = CommandLine.arguments

// The off-screen renders draw in windows that are never shown; this keeps the process out of the
// Dock and the app switcher while they do.
if arguments.contains("--render-review") || arguments.contains("--render-preview") {
    NSApplication.shared.setActivationPolicy(.prohibited)
}

if let index = arguments.firstIndex(of: "--capture-review") {
    guard index + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: \(LastTrackVersion.appExecutableName) --capture-review <folder>\n".utf8))
        exit(CLIExitCode.usage.rawValue)
    }
    CaptureMode.run(folder: URL(filePath: arguments[index + 1], directoryHint: .isDirectory))
}

if let index = arguments.firstIndex(of: "--render-review") {
    guard index + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: \(LastTrackVersion.appExecutableName) --render-review <folder>\n".utf8))
        exit(CLIExitCode.usage.rawValue)
    }
    do {
        let folder = URL(filePath: arguments[index + 1], directoryHint: .isDirectory)
        let files = try PreviewRenderer.renderReviewSet(to: folder) + PreviewRenderer.renderWindowsSet(to: folder)
        print("wrote \(files.count) images to \(arguments[index + 1])")
        exit(CLIExitCode.ok.rawValue)
    } catch {
        FileHandle.standardError.write(Data("render-review failed: \(error)\n".utf8))
        exit(1)
    }
}

if let index = arguments.firstIndex(of: "--render-preview") {
    guard index + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: \(LastTrackVersion.appExecutableName) --render-preview <png path>\n".utf8))
        exit(CLIExitCode.usage.rawValue)
    }
    do {
        // Sample times start on a whole second and the frame is drawn 0.6 s later, so no digit is
        // caught at the instant it changes.
        let start = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))
        try PreviewRenderer.renderPNG(.sampleBusyNight(now: start), to: URL(filePath: arguments[index + 1]), now: start + 0.6)
        exit(CLIExitCode.ok.rawValue)
    } catch {
        FileHandle.standardError.write(Data("render-preview failed: \(error)\n".utf8))
        exit(1)
    }
}

if arguments.contains("--uninstall-cleanup") {
    exit(UninstallCleanup.run(dryRun: DryRun.isRequested(), keepPrivilege: arguments.contains("--keep-privilege")))
}

LastTrackMenuBarApp.main()
