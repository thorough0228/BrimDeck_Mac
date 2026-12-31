import AppKit
import SwiftUI

/// The tracking area follows the SwiftUI button through layout changes. A
/// non-key panel receives enters and exits without capturing clicks or focus.
struct NavigationHoverArea: NSViewRepresentable {
    let state: DeckState
    let page: DeckPage

    func makeNSView(context: Context) -> TrackingView { TrackingView(state: state, page: page) }

    func updateNSView(_ view: TrackingView, context: Context) {
        if view.state !== state {
            view.state?.navigationViews.remove(view)
            view.state = state
            state.navigationViews.add(view)
        }
        view.page = page
    }

    final class TrackingView: NSView {
        weak var state: DeckState?
        var page: DeckPage

        init(state: DeckState, page: DeckPage) {
            self.state = state
            self.page = page
            super.init(frame: .zero)
            state.navigationViews.add(self)
            // On macOS 14+, a nonclipping NSView can report an ancestor's
            // bounds as its visibleRect, extending the target into the body.
            clipsToBounds = true
            setAccessibilityElement(false)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func mouseEntered(with event: NSEvent) {
            guard let state, state.expanded, !state.showingSheet, state.hoveredPage != page else { return }
            state.hoveredPage = page
        }

        override func mouseExited(with event: NSEvent) {
            if state?.hoveredPage == page { state?.hoveredPage = nil }
        }
    }
}

/// One deliberate step per trackpad gesture. A gesture that starts outside
/// the navigation strip cannot turn into navigation by crossing an icon.
struct NavigationScroll {
    private var distance: CGFloat = 0
    private var consumed = false
    private var active = false
    private var lastTime: TimeInterval = 0

    mutating func step(x: CGFloat, y: CGFloat, precise: Bool, phase: NSEvent.Phase,
                       momentum: NSEvent.Phase, time: TimeInterval, allowed: Bool) -> Int? {
        guard momentum.isEmpty else { return nil }
        let delta = abs(x) > abs(y) ? x : y
        if !precise && phase.isEmpty {
            self = Self()
            guard allowed, delta != 0 else { return nil }
            return delta < 0 ? 1 : -1
        }
        if !phase.isDisjoint(with: [.ended, .cancelled]) {
            self = Self()
            return nil
        }
        let timedOut = phase.isEmpty && (time < lastTime || time - lastTime >= 0.28)
        if !active || phase.contains(.began) || timedOut {
            active = true
            distance = 0
            consumed = false
        }
        lastTime = time
        if !allowed { consumed = true }
        guard !consumed else { return nil }
        distance += delta
        guard abs(distance) >= 16 else { return nil }
        consumed = true
        return distance < 0 ? 1 : -1
    }
}
