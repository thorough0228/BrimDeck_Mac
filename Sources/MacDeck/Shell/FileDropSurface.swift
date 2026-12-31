import AppKit

/// Only the visible shape is a destination. The notch-to-panel hover bridge is not.
struct FileDropTarget {
    let layout: DeckLayout
    let expanded: Bool
    let enabled: Bool

    func accepts(_ point: CGPoint, operations: NSDragOperation) -> Bool {
        guard enabled, operations.contains(.copy) else { return false }
        if !expanded { return layout.insideCompact(point) }
        let rect = layout.detailRect
        let radius = 24 * min(rect.width / DeckLayout.dashboard.width, rect.height / DeckLayout.dashboard.height)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil).contains(point)
    }

    @MainActor
    func receive(_ items: @autoclosure () -> [NSPasteboardItem], at point: CGPoint, operations: NSDragOperation,
                 transfer: TransferModel, state: DeckState, open: () -> Void) -> Bool {
        guard accepts(point, operations: operations), !transfer.isDemo else { return false }
        let urls = TransferBoard.droppedFiles(from: items())
        guard !urls.isEmpty else { return false }
        transfer.addFiles(urls)
        let requested = Set(urls.map { $0.standardized.path })
        guard transfer.files.contains(where: { $0.available && requested.contains($0.url.path) }) else { return false }
        state.transferSection = .files
        open()
        return true
    }
}

/// Register on the persistent container shared by both hosts. Hover feedback is a
/// border on the clipped surface, with no extra hit-test view and no window activation.
@MainActor
final class FileDropSurface: NSView {
    var target: (() -> FileDropTarget?)?
    var receive: ((NSPasteboard, CGPoint, NSDragOperation) -> Bool)?
    var onHover: (() -> Void)?
    private(set) var highlighted = false

    func clearFeedback() { highlight(false) }

    private func highlight(_ active: Bool) {
        guard active != highlighted else { return }
        highlighted = active
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderColor = NSColor(srgbRed: 0.38, green: 0.90, blue: 0.74, alpha: 1).cgColor
        layer?.borderWidth = active ? min(3, bounds.height / 3) : 0
        CATransaction.commit()
    }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = window.map { window in
            !(sender.draggingSource is FileDragSource)
                && target?()?.accepts(window.convertPoint(toScreen: sender.draggingLocation),
                                     operations: sender.draggingSourceOperationMask) == true
                && sender.draggingPasteboard.types?.contains(.fileURL) == true
        } ?? false
        if ok && !highlighted { onHover?() }
        highlight(ok)
        return ok ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearFeedback() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearFeedback() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { update(sender) == .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearFeedback() }
        guard let window, update(sender) == .copy else { return false }
        return receive?(sender.draggingPasteboard, window.convertPoint(toScreen: sender.draggingLocation),
                        sender.draggingSourceOperationMask) == true
    }
}
