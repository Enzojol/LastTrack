import LastTrackCore
import LastTrackUI
import Foundation

// Flags handled before SwiftUI starts:
//   --render-preview <png path>   draw the popover from sample data off screen, then exit
//   --uninstall-cleanup [--keep-privilege]   used by scripts/uninstall.sh, see UninstallCleanup
//   --dry-run (or LASTTRACK_DRY_RUN=1)   every system action logs instead of acting
// The language is settled first, so the preview and the cleanup speak it too (see `Language`).
Language.bootstrap()
let arguments = CommandLine.arguments

if let index = arguments.firstIndex(of: "--render-preview") {
    guard index + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: \(LastTrackVersion.appExecutableName) --render-preview <png path>\n".utf8))
        exit(CLIExitCode.usage.rawValue)
    }
    do {
        try PreviewRenderer.renderPNG(.sampleBusyNight(), to: URL(filePath: arguments[index + 1]))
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
