import SwiftUI

struct FileDragHandle: NSViewRepresentable {
    let urls: [URL]
    let resolve: (() -> [URL])?

    init(urls: [URL], resolve: (() -> [URL])? = nil) {
        self.urls = urls
        self.resolve = resolve
    }

    func makeNSView(context: Context) -> FileDragSource { FileDragSource() }

    func updateNSView(_ view: FileDragSource, context: Context) {
        let changed = view.urls.isEmpty != urls.isEmpty
        view.urls = urls
        view.resolve = resolve
        view.alphaValue = urls.isEmpty ? 0.30 : 1
        view.toolTip = urls.isEmpty ? nil : "拖出文件副本"
        if changed { view.window?.invalidateCursorRects(for: view) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FileDragSource, context: Context) -> CGSize? {
        CGSize(width: 30, height: 30)
    }
}

@MainActor
final class FileDragSource: NSView, NSDraggingSource {
    var urls: [URL] = []
    var resolve: (() -> [URL])?
    private var origin: CGPoint?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        let icon = NSImageView(frame: bounds)
        icon.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "拖出文件副本")
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        icon.autoresizingMask = [.width, .height]
        addSubview(icon)
    }

    required init?(coder: NSCoder) { fatalError("FileDragSource does not use a nib") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { urls.isEmpty || super.hitTest(point) == nil ? nil : self }
    override func resetCursorRects() {
        if !urls.isEmpty { addCursorRect(bounds, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) { origin = urls.isEmpty ? nil : event.locationInWindow }
    override func mouseUp(with event: NSEvent) { origin = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let origin, hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 3
        else { return }
        self.origin = nil
        let files = Self.validated(urls, resolve: resolve)
        guard !files.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        let items = files.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: icon)
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    static func validated(_ urls: [URL], resolve: (() -> [URL])?) -> [URL] {
        guard !urls.isEmpty else { return [] }
        // An empty result means the identity check failed. Never use the stale display URL.
        let files = resolve?() ?? urls
        guard !files.isEmpty, files.allSatisfy({ TransferBoard.localFile($0) && FileManager.default.fileExists(atPath: $0.path) })
        else { return [] }
        return files
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
