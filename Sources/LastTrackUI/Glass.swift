import AppKit
import SwiftUI

// The one place that calls the Liquid Glass API. On macOS 26 the helpers below use the system
// glass; before it, a system material with a hairline rim, so the package still runs on macOS 14
// and no view writes `#available` itself. Only the regular glass is used: the clear one needs a
// bright, busy backdrop to stay legible, which a menu-bar app never controls.
//
// The menu-bar panel already sits on the glass that macOS draws for its window: nothing in it
// calls these surfaces, and a glass surface never goes on top of another one.

extension View {
    /// Puts the view on one glass surface of `shape`, tinted with `tint` when given.
    ///
    /// On macOS 26, `glassEffect(.regular)`, which adapts by itself to Reduce Transparency and
    /// Increase Contrast. Before it, the regular material with a hairline rim, opaque under Reduce
    /// Transparency. In a static render, an opaque stand-in of the same shape: `ImageRenderer`
    /// draws nothing inside a glass effect.
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint))
    }

    /// Lets the glass surfaces inside the view blend and draw in one pass on macOS 26
    /// (`GlassEffectContainer`); `spacing` is how close two of them come before they merge.
    /// A plain container before macOS 26 and in a static render.
    func glassGroup(spacing: CGFloat? = nil) -> some View {
        modifier(GlassGroup(spacing: spacing))
    }

    /// Styles a button as glass on macOS 26 (`glass`, or `glassProminent` when `prominent`), as a
    /// bordered button before it and in a static render. `tint` colours a prominent button; its
    /// label draws white so the word stays readable on the colour. Keep prominence for the one
    /// action of a surface that deserves it.
    func glassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassButton(prominent: prominent, tint: tint))
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?

    @Environment(\.staticRender) private var staticRender
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// How strongly a tint shows on the material and on the static stand-in.
    private static var tintOpacity: Double { 0.18 }

    func body(content: Content) -> some View {
        if staticRender {
            content.background { fallback(opaque: true) }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(tint), in: shape)
        } else {
            content.background { fallback(opaque: reduceTransparency) }
        }
    }

    private func fallback(opaque: Bool) -> some View {
        ZStack {
            if opaque {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
            }
            if let tint { shape.fill(tint.opacity(Self.tintOpacity)) }
            shape.stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        }
    }
}

private struct GlassGroup: ViewModifier {
    let spacing: CGFloat?

    @Environment(\.staticRender) private var staticRender

    func body(content: Content) -> some View {
        if staticRender {
            content
        } else if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

private struct GlassButton: ViewModifier {
    let prominent: Bool
    let tint: Color?

    @Environment(\.staticRender) private var staticRender

    func body(content: Content) -> some View {
        styled(content).tint(tint)
    }

    @ViewBuilder private func styled(_ content: Content) -> some View {
        if !staticRender, #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent).foregroundStyle(.white)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent).foregroundStyle(.white)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
