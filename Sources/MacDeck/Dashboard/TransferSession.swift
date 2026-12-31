import Combine
import Foundation

/// Per-display UI state. Retain only opaque revisions for confirmations and IDs for details.
@MainActor
final class TransferSession: ObservableObject {
    enum Preview { case filtered, detail, filesFiltered }
    enum Layer {
        case list, filters, privacy
        case clip(UUID), file(UUID)
        case clearClips(Set<UUID>, filtered: Bool)
        case clearFiles(Set<UUID>, scope: String)
    }

    private weak var state: DeckState?
    private weak var transfer: TransferModel?
    private var observers = Set<AnyCancellable>()
    @Published var query = "" {
        didSet {
            if query != oldValue {
                clipPage = 0
                filePage = 0
                pruneSelection()
                cancelPendingRemoval()
                updateCancel()
            }
        }
    }
    @Published var favoritesOnly = false { didSet { clipPage = 0; cancelPendingRemoval() } }
    @Published var kind: ClipKind? { didSet { clipPage = 0; cancelPendingRemoval() } }
    @Published var fileFilter: ShelfFilter = .all { didSet { filePage = 0; pruneSelection(); cancelPendingRemoval() } }
    @Published var clipPage = 0
    @Published var filePage = 0
    @Published var selection = Set<UUID>()
    @Published var editing = false { didSet { updateCancel() } }
    @Published var layer: Layer = .list {
        didSet {
            if editing { editing = false }
            updateCancel()
        }
    }

    init(state: DeckState, transfer: TransferModel) {
        self.state = state
        self.transfer = transfer
        state.$expanded.removeDuplicates().dropFirst().sink { [weak self] open in
            if !open { self?.reset() }
        }.store(in: &observers)
        state.$page.removeDuplicates().dropFirst().sink { [weak self] page in
            if page != .transfer, self?.state?.page == .transfer { self?.reset() }
        }.store(in: &observers)
        state.$transferSection.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.layer = .list
            self?.selection.removeAll()
        }.store(in: &observers)
        state.$pinned.removeDuplicates().dropFirst().sink { [weak self] pinned in
            if !pinned && self?.editing == true { self?.editing = false }
        }.store(in: &observers)
        transfer.$isDemo.removeDuplicates().dropFirst().sink { [weak self] _ in self?.reset() }
            .store(in: &observers)
    }

    var isList: Bool {
        switch layer {
        case .list, .filters: return true
        default: return false
        }
    }
    var showingDetail: Bool {
        switch layer {
        case .clip, .file: return true
        default: return false
        }
    }
    var hasKeyword: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var clipsFiltered: Bool { hasKeyword || favoritesOnly || kind != nil }
    var filesFiltered: Bool { hasKeyword || fileFilter != .all }
    var clips: [ClipRecord] { transfer?.matches(query, favoritesOnly: favoritesOnly, kind: kind) ?? [] }
    var files: [ShelfEntry] { transfer?.matchingFiles(query, filter: fileFilter) ?? [] }
    var selected: [ShelfEntry] { files.filter { selection.contains($0.id) } }

    private func cancelPendingRemoval() {
        switch layer {
        case .clearClips, .clearFiles: layer = .list
        default: break
        }
    }

    func toggleAll() {
        let visible = Set(files.map(\.id))
        selection = visible.isSubset(of: selection) ? [] : visible
    }

    func copySelection() {
        guard let state, state.expanded, state.page == .transfer, state.transferSection == .files,
              isList, let transfer, !transfer.isDemo else { return }
        let entries = selected
        guard !entries.isEmpty, entries.allSatisfy(\.available) else { return }
        transfer.copyFiles(entries.map(\.id))
    }

    func pruneSelection() {
        guard !selection.isEmpty else { return }
        let visible = selection.intersection(files.map(\.id))
        if visible != selection { selection = visible }
    }

    func targets(for id: UUID) -> [ShelfEntry] {
        let visible = files
        guard let row = visible.first(where: { $0.id == id }) else { return [] }
        return selection.contains(id) ? visible.filter { selection.contains($0.id) } : [row]
    }

    func canDrag(_ id: UUID, ids: [UUID]) -> Bool {
        guard let state, state.expanded, state.page == .transfer, state.transferSection == .files,
              isList, transfer?.isDemo == false, !ids.isEmpty else { return false }
        let current = targets(for: id)
        return current.map(\.id) == ids && current.allSatisfy(\.available)
    }

    func beginSearch() {
        guard let state, state.page == .transfer, state.expanded else { return }
        state.forInteraction()
        layer = .list
        editing = true
    }

    func detail(_ id: UUID, file: Bool) {
        guard let state, state.expanded, state.page == .transfer,
              (state.transferSection == .files) == file else { return }
        state.forInteraction()
        layer = file ? .file(id) : .clip(id)
    }

    func requestRemoval(selectedOnly: Bool = false) {
        guard let state, state.expanded, state.page == .transfer else { return }
        state.forInteraction()
        if state.transferSection == .clipboard {
            let snapshot = clips
            guard !snapshot.isEmpty else { return }
            layer = .clearClips(Set(snapshot.map(\.revision)), filtered: clipsFiltered)
        } else {
            let snapshot = selectedOnly ? selected : files
            guard !snapshot.isEmpty else { return }
            layer = .clearFiles(Set(snapshot.map(\.revision)), scope: selectedOnly ? "所选" : filesFiltered ? "当前匹配的" : "全部")
        }
    }

    func confirmRemoval() {
        guard let transfer, let state, state.expanded, state.page == .transfer else { return }
        switch layer {
        case .clearClips(let snapshot, _) where state.transferSection == .clipboard:
            transfer.removeClipRevisions(snapshot)
        case .clearFiles(let snapshot, _) where state.transferSection == .files:
            transfer.removeFileRevisions(snapshot)
            selection.removeAll()
        default: break
        }
        layer = .list
    }

    private func updateCancel() {
        guard let state else { return }
        if case .list = layer, !editing, query.isEmpty {
            state.onCancelTransfer = nil
        } else {
            state.onCancelTransfer = { [weak self] in
                guard let self else { return }
                if self.editing { self.editing = false }
                else if case .list = self.layer { self.query = "" }
                else { self.layer = .list }
            }
        }
    }

    func reset() {
        layer = .list
        query = ""
        kind = nil
        favoritesOnly = false
        fileFilter = .all
        selection.removeAll()
        state?.onCancelTransfer = nil
    }

    func preview(_ sample: Preview, model: DashboardModel, state: DeckState) {
        guard model.isDemo, model.transfer.isDemo, model.transfer === transfer, self.state === state else { return }
        reset()
        state.transferSection = sample == .filesFiltered ? .files : .clipboard
        switch sample {
        case .filtered:
            query = "设计"
            kind = .text
        case .detail:
            if let clip = clips.first(where: { $0.kind == .image }) ?? clips.first { layer = .clip(clip.id) }
        case .filesFiltered:
            query = "设计"
            selection = Set(files.map(\.id))
        }
    }
}
