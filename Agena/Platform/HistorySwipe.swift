import SwiftUI

/// What a Back or Forward swipe reports, whichever device it comes from.
struct HistorySwipeHandler {
    let canSwipe: (HistoryDirection) -> Bool
    /// The part of the way the page has moved, from 0 to 1.
    let update: (HistoryDirection, CGFloat) -> Void
    /// The swipe ended. True when the page should change.
    let settle: (Bool) -> Void
}

extension View {
    /// Swiping from a screen edge on iPhone and iPad, or with two fingers on a trackpad.
    func historySwipe(_ handler: HistorySwipeHandler) -> some View {
        #if os(macOS)
        background { TrackpadSwipe(handler: handler).accessibilityHidden(true) }
        #else
        gesture(EdgeSwipe(direction: .back, handler: handler))
            .gesture(EdgeSwipe(direction: .forward, handler: handler))
        #endif
    }
}

#if os(iOS)
import UIKit

private struct EdgeSwipe: UIGestureRecognizerRepresentable {
    let direction: HistoryDirection
    let handler: HistorySwipeHandler

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canBegin: () -> Bool = { false }
        var lastMovement: TimeInterval = 0

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { canBegin() }

        /// Blocks that scroll sideways wait until it's clear that this isn't an edge swipe.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = direction == .back ? .left : .right
        recognizer.delegate = context.coordinator
        updateUIGestureRecognizer(recognizer, context: context)
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        context.coordinator.canBegin = { handler.canSwipe(direction) }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        guard let view = recognizer.view, view.bounds.width > 0 else { return }
        let sign: CGFloat = direction == .back ? 1 : -1
        let progress = sign * recognizer.translation(in: view).x / view.bounds.width
        // UIKit keeps reporting the last speed after the finger has stopped.
        let now = ProcessInfo.processInfo.systemUptime
        let isMoving = now - context.coordinator.lastMovement < 0.1
        let speed = isMoving ? sign * recognizer.velocity(in: view).x : 0
        switch recognizer.state {
        case .began, .changed:
            context.coordinator.lastMovement = now
            handler.update(direction, progress)
        // Far enough, or a flick. Moving back towards the edge cancels.
        case .ended: handler.settle(speed > 400 || (progress > 1 / 3 && speed > -100))
        case .cancelled, .failed: handler.settle(false)
        default: break
        }
    }
}
#else
import AppKit

private struct TrackpadSwipe: NSViewRepresentable {
    let handler: HistorySwipeHandler

    final class SwipeView: NSView {
        var handler: HistorySwipeHandler?
        private var monitor: Any?
        /// One trackpad gesture either scrolls or swipes. Its first movement decides.
        private var isUndecided = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === window, startsSwipe(event) else { return event }
                return nil
            }
        }

        private func removeMonitor() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }

        isolated deinit { removeMonitor() }

        private func startsSwipe(_ event: NSEvent) -> Bool {
            if event.phase == .began { isUndecided = true }
            let x = event.scrollingDeltaX, y = event.scrollingDeltaY
            guard isUndecided, event.phase == .began || event.phase == .changed, x != 0 || y != 0
            else { return false }
            isUndecided = false

            let direction = x > 0 ? HistoryDirection.back : .forward
            guard abs(x) > abs(y), NSEvent.isSwipeTrackingFromScrollEventsEnabled,
                  window?.attachedSheet == nil, let handler, handler.canSwipe(direction),
                  bounds.contains(convert(event.locationInWindow, from: nil)),
                  !canScroll(direction, at: event.locationInWindow) else { return false }

            event.trackSwipeEvent(
                options: [.lockDirection, .clampGestureAmount],
                dampenAmountThresholdMin: direction == .forward ? -1 : 0, max: direction == .back ? 1 : 0
            ) { amount, _, isComplete, _ in
                // The system also animates the rest of the way after the fingers have left.
                let progress = direction == .back ? amount : -amount
                handler.update(direction, progress)
                if isComplete { handler.settle(progress > 0.5) }
            }
            return true
        }

        /// Whether something under the pointer can still scroll sideways, such as a wide block.
        private func canScroll(_ direction: HistoryDirection, at point: NSPoint) -> Bool {
            func search(_ view: NSView) -> Bool {
                // Pages of hidden tabs are transparent.
                guard !view.isHidden, view.alphaValue > 0, view.bounds.contains(view.convert(point, from: nil)) else { return false }
                if let scrollView = view as? NSScrollView, let document = scrollView.documentView {
                    let shown = scrollView.documentVisibleRect
                    if direction == .back ? shown.minX > document.bounds.minX + 1
                        : shown.maxX < document.bounds.maxX - 1 { return true }
                }
                return view.subviews.contains(where: search)
            }
            return window?.contentView.map(search) ?? false
        }
    }

    func makeNSView(context: Context) -> SwipeView { SwipeView() }
    func updateNSView(_ view: SwipeView, context: Context) { view.handler = handler }
}
#endif
