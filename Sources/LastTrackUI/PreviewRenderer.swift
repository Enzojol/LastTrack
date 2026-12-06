import LastTrackCore
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public enum PreviewRenderError: Error, Equatable, CustomStringConvertible {
    case renderFailed
    case writeFailed(String)

    public var description: String {
        switch self {
        case .renderFailed: "the view produced no image"
        case .writeFailed(let path): "could not write PNG to \(path)"
        }
    }
}

/// Off-screen rendering for `LastTrackApp --render-preview <png path>`, because build agents
/// cannot take screenshots. Materials do not draw off screen, so the views are told to use an
/// opaque stand-in with the same tint.
public enum PreviewRenderer {
    /// Pixel scale of every preview.
    static let scale: CGFloat = 2

    @MainActor
    public static func renderPNG(_ state: PopoverState, to url: URL) throws {
        try write(PopoverView(state: state, actions: .noop), to: url)
    }

    /// The countdown panel, for the same kind of check.
    @MainActor
    public static func renderCountdownPNG(secondsLeft: Int, to url: URL) throws {
        try write(CountdownPanelView(secondsLeft: secondsLeft, onCancel: {}), to: url)
    }

    @MainActor
    private static func write(_ content: some View, to url: URL) throws {
        let renderer = ImageRenderer(
            content: content
                .environment(\.staticRender, true)
                .environment(\.colorScheme, .dark))
        renderer.scale = scale
        guard let image = renderer.cgImage else { throw PreviewRenderError.renderFailed }
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PreviewRenderError.writeFailed(url.path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PreviewRenderError.writeFailed(url.path) }
    }
}
