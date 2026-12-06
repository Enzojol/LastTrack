import AgentWakeCore
import Foundation
import SwiftUI

/// Off-screen rendering for `AgentWakeApp --render-preview <png path>`, because build agents
/// cannot take screenshots.
///
/// Owner of AgentWakeUI must make `renderPNG` draw `PopoverView(state:actions: .noop)` with
/// `ImageRenderer` at scale 2 on a dark background (materials do not render off screen, so use an
/// opaque stand-in colour), write a PNG to `url`, and throw on any failure. Must run on the main actor.
public enum PreviewRenderer {
    @MainActor
    public static func renderPNG(_ state: PopoverState, to url: URL) throws {
        throw AgentWakeError.notImplemented("PreviewRenderer.renderPNG")
    }
}
