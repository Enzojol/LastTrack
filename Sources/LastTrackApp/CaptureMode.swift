import AppKit
import LastTrackCore
import LastTrackUI
import SwiftUI

/// `LastTrackApp --capture-review <folder>`: pictures of real glass, for a person at a Mac with a
/// screen.
///
/// The off-screen renders (`--render-review`) cannot draw Liquid Glass, so this mode puts a short
/// list of states on screen and photographs them. For each case, in English and French, Light and
/// Dark, it shows a backdrop window of its own (`StageBackdrop`) and, over it, the view in the
/// window the app would use: the panel on one glass surface as `MenuBarExtra` gives it, the
/// countdown alert in a clear window, Settings and the clock chooser in a titled window. Once the
/// frame has settled it captures only the backdrop's rectangle with `screencapture -x -R`, never
/// the whole screen, and closes both windows. Last, eight frames of the busy panel a quarter of a
/// second apart, English and Dark, for the animation.
///
/// It starts no store, no socket and no menu-bar item, never takes focus from the frontmost app,
/// and ignores the mouse. It needs Screen Recording permission for whatever runs it (Terminal,
/// say); without it the captures show the desktop picture only. A watchdog ends the process if a
/// run ever hangs.
@MainActor
enum CaptureMode {
    /// Far more than a run takes (about a minute and a half).
    static let limit: TimeInterval = 600

    static func run(folder: URL) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let driver = CaptureDriver(folder: folder)
        app.delegate = driver
        withExtendedLifetime(driver) { app.run() }
        exit(CLIExitCode.ok.rawValue)
    }
}

@MainActor
private final class CaptureDriver: NSObject, NSApplicationDelegate {
    let folder: URL

    /// Time for a freshly shown window to lay out, draw and let its glass settle.
    private static let settle: TimeInterval = 1.0
    /// Time for a frame of the animation after its clock moved.
    private static let frameSettle: TimeInterval = 0.5

    init(folder: URL) {
        self.folder = folder
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let limit = CaptureMode.limit
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
            FileHandle.standardError.write(Data("capture-review: stopped after \(Int(limit)) s\n".utf8))
            exit(3)
        }
        Task { @MainActor in
            exit(await self.captureAll())
        }
    }

    private func captureAll() async -> Int32 {
        guard let screen = NSScreen.main else {
            FileHandle.standardError.write(Data("capture-review: no screen to show the windows on\n".utf8))
            return 1
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("capture-review: cannot create \(folder.path)\n".utf8))
            return 1
        }
        // The states start on a whole second and their clocks stop 0.6 s later, as in the renders.
        let stateTime = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))
        let instant = stateTime + 0.6
        var written = 0
        var failed: [String] = []
        for language in Language.allCases {
            // Views read their words when they draw, after this returns: the process language is
            // the one they see.
            Language.setProcessLanguage(language)
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                NSApp.appearance = NSAppearance(named: appearance)
                for capture in PreviewRenderer.CaptureCase.allCases {
                    let url = folder.appending(path: "\(capture.rawValue)-\(language.rawValue)-\(name).png")
                    let stage = CaptureStage(
                        view: capture.view(stateTime: stateTime, instant: instant), window: capture.window,
                        title: capture.title, screen: screen)
                    await pause(Self.settle)
                    if await stage.capture(to: url) { written += 1 } else { failed.append(url.lastPathComponent) }
                    stage.close()
                }
            }
        }
        Language.setProcessLanguage(.english)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let motion = CaptureStage(
            view: PreviewRenderer.capturedMotionFrame(stateTime: stateTime, instant: instant), window: .menuBarPanel,
            title: nil, screen: screen)
        await pause(Self.settle)
        for frame in 0..<8 {
            if frame > 0 {
                motion.show(PreviewRenderer.capturedMotionFrame(stateTime: stateTime, instant: instant + Double(frame) * 0.25))
                await pause(Self.frameSettle)
            }
            let url = folder.appending(path: "busy-motion-\(frame).png")
            if await motion.capture(to: url) { written += 1 } else { failed.append(url.lastPathComponent) }
        }
        motion.close()

        print("captured \(written) images to \(folder.path)")
        guard failed.isEmpty else {
            FileHandle.standardError.write(Data("capture-review: no image for \(failed.joined(separator: ", "))\n".utf8))
            return 1
        }
        return CLIExitCode.ok.rawValue
    }
}

/// One case on screen: the backdrop window and, centred over it, the window holding the view.
@MainActor
private final class CaptureStage {
    private let backdrop: NSWindow
    private let window: NSWindow
    private let host: NSHostingView<AnyView>
    /// What is captured: the backdrop's rectangle, in screen coordinates.
    let rect: NSRect

    /// Above the Dock and its labels, so nothing of another app lands in a capture; the backdrop
    /// sits one level under the window.
    static let level = NSWindow.Level.popUpMenu

    init(view: AnyView, window kind: PreviewRenderer.CaptureCase.Window, title: String?, screen: NSScreen) {
        let margin = PreviewRenderer.captureMargin
        let visible = screen.visibleFrame
        host = NSHostingView(rootView: view)
        var size = host.fittingSize

        switch kind {
        case .menuBarPanel, .alert:
            window = KeyLookPanel(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            // A clear borderless window with a shadow draws a hairline box: the views draw their own.
            window.hasShadow = false
            if kind == .alert { window.appearance = NSAppearance(named: .darkAqua) }
        case .titled:
            window = KeyLookPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel], backing: .buffered, defer: false)
            window.title = title ?? ""
        }
        // A window taller than the screen is cut to it, title bar and margin included.
        let chrome = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).height - size.height
        size.height = min(size.height, visible.height - 2 * margin - chrome)
        window.level = CaptureStage.level
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = host
        window.setContentSize(size)
        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: (visible.midX - frame.width / 2).rounded(), y: (visible.midY - frame.height / 2).rounded()))
        rect = window.frame.insetBy(dx: -margin, dy: -margin).intersection(screen.frame)

        backdrop = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.isOpaque = true
        backdrop.hasShadow = false
        backdrop.level = NSWindow.Level(rawValue: CaptureStage.level.rawValue - 1)
        backdrop.ignoresMouseEvents = true
        backdrop.isReleasedWhenClosed = false
        backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backdrop.contentView = NSHostingView(rootView: StageBackdrop())
        backdrop.setFrame(rect, display: true)

        backdrop.orderFrontRegardless()
        // Shown, never made key: the frontmost app keeps the keyboard, and the window still draws
        // its controls as the key window does (see KeyLookPanel).
        window.orderFrontRegardless()
    }

    /// Swaps the view in place (a frame of the animation).
    func show(_ view: AnyView) {
        host.rootView = view
    }

    /// Captures the backdrop's rectangle into `url`; false when no image came out.
    func capture(to url: URL) async -> Bool {
        guard !rect.isEmpty else { return false }
        // `screencapture -R` takes the top-left corner from the top of the main display.
        let top = (NSScreen.screens.first?.frame.maxY ?? rect.maxY) - rect.maxY
        let region = [rect.minX, top, rect.width, rect.height].map { String(Int($0.rounded())) }.joined(separator: ",")
        let status = await screencapture(["-x", "-R", region, url.path])
        return status == 0 && FileManager.default.fileExists(atPath: url.path)
    }

    func close() {
        window.orderOut(nil)
        backdrop.orderOut(nil)
        window.contentView = nil
        backdrop.contentView = nil
    }
}

/// A panel that draws its controls as the key window does (accent-coloured switches, a tinted
/// prominent button) without taking the keyboard: AppKit asks the window `hasKeyAppearance`, an
/// undocumented question. Should a later macOS stop asking, the controls show their inactive grey.
private final class KeyLookPanel: NSPanel {
    @objc func hasKeyAppearance() -> Bool { true }
}

/// Runs /usr/sbin/screencapture without blocking the main thread; its exit status, or -1.
private func screencapture(_ arguments: [String]) async -> Int32 {
    await withCheckedContinuation { (continuation: CheckedContinuation<Int32, Never>) in
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
        do {
            try process.run()
        } catch {
            continuation.resume(returning: -1)
        }
    }
}

private func pause(_ seconds: TimeInterval) async {
    try? await Task.sleep(for: .seconds(seconds))
}
