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
    /// Transparency. In a static render, an opaque stand-in of the same shape: the review renders
    /// draw the real view in a window that is never shown, where glass has no backdrop to sample,
    /// so the stand-in keeps the surface's shape and size visible. A static render draws the real
    /// menu button and the other system controls; only the glass is replaced.
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint))
    }

    /// Styles a button as glass on macOS 26 (`glass`, or `glassProminent` when `prominent`), as a
    /// bordered button before it and in a static render. `tint` colours a prominent button. The system
    /// recolours the label of a prominent glass button from that tint, whatever is set on the
    /// button from outside, so a label that must be white sets `Tone.onFill` on its own text, inside
    /// the button, over a tint that carries white (`Tone.cautionFill`). Keep prominence for the one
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
                shape.fill(Tone.opaqueSurface)
            } else {
                shape.fill(.regularMaterial)
            }
            if let tint { shape.fill(tint.opacity(Self.tintOpacity)) }
            shape.stroke(Tone.rim, lineWidth: 0.5)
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
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
