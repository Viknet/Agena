import SwiftUI

extension View {
    /// Pinching changes the size of the text on all pages.
    func pageZoom(_ app: AppModel) -> some View { modifier(PageZoom(app: app)) }
}

/// During the gesture the page is only stretched. Afterwards its text is laid out in the new size.
private struct PageZoom: ViewModifier {
    private struct Pinch: Equatable {
        var scale: CGFloat
        var anchor: UnitPoint
    }

    let app: AppModel
    @GestureState private var pinch: Pinch?

    private func scale(_ magnification: CGFloat) -> CGFloat {
        var style = app.style
        style.zoom(by: magnification)
        return style.zoom / app.style.zoom
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(pinch?.scale ?? 1, anchor: pinch?.anchor ?? .center)
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.03)
                .updating($pinch) { value, pinch, _ in
                    pinch = Pinch(scale: scale(value.magnification), anchor: value.startAnchor)
                }
                .onEnded { app.style.zoom(by: $0.magnification) })
            .overlay(alignment: .top) {
                if let pinch { ZoomLabel(zoom: app.style.zoom * pinch.scale) }
            }
    }
}

private struct ZoomLabel: View {
    let zoom: Double

    var body: some View {
        Text(zoom, format: .percent.precision(.fractionLength(0)))
            .font(.headline.monospacedDigit())
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .padding(12)
            .allowsHitTesting(false)
    }
}

/// Shows the zoom for a moment after it has changed.
struct ZoomIndicator: View {
    let zoom: Double
    @State private var isVisible = false
    @State private var changes = 0

    var body: some View {
        ZStack {
            if isVisible { ZoomLabel(zoom: zoom).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.2), value: isVisible)
        .onChange(of: zoom) { changes += 1 }
        .task(id: changes) {
            guard changes > 0 else { return }
            isVisible = true
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { isVisible = false }
        }
    }
}
