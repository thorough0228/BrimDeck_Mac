import AppKit
import SwiftUI

/// The tracking area follows the SwiftUI button through layout changes. A
/// non-key panel receives enters and exits without capturing clicks or focus.
struct NavigationHoverArea: NSViewRepresentable {
    let state: DeckState
    let page: DeckPage

    func makeNSView(context: Context) -> TrackingView { TrackingView(state: state, page: page) }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.state = state
        view.page = page
    }

    final class TrackingView: NSView {
        weak var state: DeckState?
        var page: DeckPage

        init(state: DeckState, page: DeckPage) {
            self.state = state
            self.page = page
            super.init(frame: .zero)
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
