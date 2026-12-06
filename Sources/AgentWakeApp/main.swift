import AgentWakeCore
import AgentWakeUI
import Foundation

// Flags handled before SwiftUI starts:
//   --render-preview <png path>   draw the popover from sample data off screen, then exit
//   --dry-run (or AGENTWAKE_DRY_RUN=1)   every system action logs instead of acting
let arguments = CommandLine.arguments

if let index = arguments.firstIndex(of: "--render-preview") {
    guard index + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: AgentWakeApp --render-preview <png path>\n".utf8))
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

AgentWakeMenuBarApp.main()
