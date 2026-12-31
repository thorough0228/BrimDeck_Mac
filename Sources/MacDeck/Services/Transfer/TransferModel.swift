import AppKit
import Combine

enum TransferSection: Hashable { case clipboard, files }

struct ClipRecord: Identifiable {
    let id: UUID
    let payload: ClipPayload
    let createdAt: Date
    var favorite: Bool { didSet { if favorite != oldValue { revision = UUID() } } }
    let preview: String
    let kind: ClipKind
    fileprivate(set) var revision = UUID()

    init(id: UUID, payload: ClipPayload, createdAt: Date, favorite: Bool, preview: String) {
        self.id = id
        self.payload = payload
        self.createdAt = createdAt
        self.favorite = favorite
        self.preview = preview
        self.kind = ClipKind.classify(payload)
    }
}

/// The only persisted transfer state. The app delegate opts in on a normal launch.
struct TransferPreferences: Codable, Equatable {
    let excludedApps: [String]
    let retentionMinutes: Int

    var isValid: Bool {
        [15, 60, 1440].contains(retentionMinutes) && excludedApps.count <= 64 &&
        Set(excludedApps).count == excludedApps.count &&
        excludedApps.allSatisfy { TransferPolicy.bundleID($0) == $0 }
    }
}

@MainActor
final class TransferModel: ObservableObject {
    @Published private(set) var clips: [ClipRecord] = []
    @Published private(set) var files: [ShelfEntry] = []
    @Published private(set) var monitoring = false
    @Published private(set) var isDemo = false
    @Published private(set) var status = ""
    @Published private(set) var excludedApps: [String] = []
    @Published private(set) var retentionMinutes = 60
    @Published private(set) var privacyBlocked = false
    private var restoreAfterDemo = false
    private var readPreferences: (() -> Any?)?
    private var savePreferences: ((Data) -> Void)?

    private struct Session {
        var clips: [ClipRecord]
        let files: [ShelfEntry]
        let excludedApps: [String]
        let retention: Int
        let privacyBlocked: Bool
    }

    private let board: TransferPasteboard
    private let now: () -> Date
    private let frontmostID: () -> String?
    private let reveal: (URL) -> Void
    private var started = false
    private var suspended: Session?
    private var watchTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private(set) var expiryDeadline: Date?
    private var clockObserver: AnyCancellable?
    private var lastChange: Int?
    private var excludedChange: Int?
    private var active: Bool { started && !isDemo }

    convenience init() { self.init(board: TransferBoard()) }

    convenience init(board: TransferBoard) {
        self.init(device: board, now: Date.init,
                  frontmostID: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                  reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) })
    }

    init(device: TransferPasteboard, now: @escaping () -> Date,
         frontmostID: @escaping () -> String?, reveal: @escaping (URL) -> Void) {
        self.board = device
        self.now = now
        self.frontmostID = frontmostID
        self.reveal = reveal
    }

    deinit {
        watchTask?.cancel()
        expiryTask?.cancel()
    }

    func useStandardPreferences() {
        let key = "macdeck.transfer.privacy.v1"
        usePreferences(read: { UserDefaults.standard.object(forKey: key) },
                       save: { UserDefaults.standard.set($0, forKey: key) })
    }

    func usePreferences(read: @escaping () -> Any?, save: @escaping (Data) -> Void) {
        guard !started else { return }
        readPreferences = read
        savePreferences = save
    }

    private func restorePreferences() {
        guard !isDemo, let stored = readPreferences?() else { return }
        guard let data = stored as? Data, data.count <= 32768,
              let values = try? JSONDecoder().decode(TransferPreferences.self, from: data),
              values.isValid else {
            privacyBlocked = true
            status = "隐私规则损坏，已停用收录，请在隐私设置中重置"
            return
        }
        excludedApps = values.excludedApps
        retentionMinutes = values.retentionMinutes
    }

    private func persistPreferences() {
        guard active, !privacyBlocked, let savePreferences else { return }
        let values = TransferPreferences(excludedApps: excludedApps, retentionMinutes: retentionMinutes)
        if let data = try? JSONEncoder().encode(values) { savePreferences(data) }
    }

    func resetPrivacyPreferences() {
        guard active, privacyBlocked else { return }
        stopWatching()
        excludedApps = []
        retentionMinutes = 60
        privacyBlocked = false
        persistPreferences()
        status = "已重置隐私规则，请重新添加排除应用"
    }

    func start() {
        guard !started else { return }
        started = true
        restoreAfterDemo = isDemo
        restorePreferences()
        // No pasteboard, foreground process or filesystem lookup at startup.
        scheduleExpiry()
    }

    func stop() {
        started = false
        stopWatching()
        expiryTask?.cancel()
        expiryTask = nil
        expiryDeadline = nil
        clockObserver = nil
        suspended = nil
        excludedChange = nil
        clips = []
        files = []
        excludedApps = []
        privacyBlocked = false
        retentionMinutes = 60
        status = ""
        isDemo = false
    }

    func setDemo(_ demo: Bool) {
        guard demo != isDemo else { return }
        stopWatching()
        expire()
        status = ""
        if demo {
            suspended = Session(clips: clips, files: files, excludedApps: excludedApps,
                                retention: retentionMinutes, privacyBlocked: privacyBlocked)
            clips = []
            files = []
            excludedApps = []
            retentionMinutes = 60
            privacyBlocked = false
            isDemo = true
            clips = TransferDemo.clips(now: now())
            files = TransferDemo.files()
        } else {
            clips = []
            files = []
            isDemo = false
            if let session = suspended {
                retentionMinutes = session.retention
                privacyBlocked = session.privacyBlocked
                excludedApps = session.excludedApps
                // A confirmation captured before entering demo cannot follow the
                // same IDs back into the real session.
                clips = session.clips.map { var item = $0; item.revision = UUID(); return item }
                files = session.files.map { $0.invalidatingSnapshot() }
            }
            suspended = nil
            if restoreAfterDemo { restoreAfterDemo = false; restorePreferences() }
            refreshFiles()
        }
        scheduleExpiry()
    }

    // MARK: Clipboard lifecycle

    func setMonitoring(_ enabled: Bool) {
        guard active else { return }
        guard enabled else {
            stopWatching()
            status = "已停止记录"
            return
        }
        guard !monitoring, allowRead(manual: false) else { return }
        // Snapshot only the change counter. Never collect content from before opt-in.
        lastChange = board.changeCount
        monitoring = true
        status = "仅记录此后复制的新内容"
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard !Task.isCancelled, let self, self.active, self.monitoring else { return }
                self.poll()
            }
        }
    }

    private func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
        lastChange = nil
        monitoring = false
    }

    private func allowRead(manual: Bool) -> Bool {
        guard !privacyBlocked else {
            status = "隐私规则损坏，已停用收录，请在隐私设置中重置"
            return false
        }
        switch board.access {
        case .allowed: return true
        case .manual:
            if monitoring { stopWatching() }
            if manual { return true }
            status = "请手动收录，或在系统设置中始终允许粘贴"
        case .denied:
            stopWatching()
            status = "系统禁止读取，请检查粘贴权限"
        }
        return false
    }

    func poll() {
        guard active, monitoring, allowRead(manual: false) else { return }
        let count = board.changeCount
        guard count != lastChange else { return }
        collect(change: count, manual: false)
    }

    func captureNow() {
        guard active, allowRead(manual: true) else { return }
        collect(change: board.changeCount, manual: true)
    }

    private func collect(change: Int, manual: Bool) {
        lastChange = change
        guard change != excludedChange, !TransferPolicy.excludes(frontmostID(), custom: excludedApps) else {
            excludedChange = change
            if manual { status = "来源已排除或无法确认，未收录" }
            return
        }
        // Recheck after looking up the foreground process. Do not retry a manual read
        // or a sensitive item from a timer if access changed during the operation.
        guard allowRead(manual: manual), board.changeCount == change else { return }
        do {
            guard let payload = try board.capture() else {
                if manual { status = "无可收录内容，已跳过敏感项和文件" }
                return
            }
            guard active, allowRead(manual: manual), board.changeCount == change else { return }
            expire()
            guard let result = TransferPolicy.inserting(payload, into: clips, at: now()) else {
                status = "内容无效或容量已满，请移除部分收藏"
                return
            }
            clips = result
            status = manual ? "已收录到本次历史" : ""
            scheduleExpiry()
        } catch {
            if !allowRead(manual: manual) { return }
            status = (error as? BoardFailure)?.errorDescription ?? "收录失败，请重试"
        }
    }

    private func didWrite(_ success: Bool, message: String) {
        // Mark the exact write generation, not the payload. A future intentional
        // re-copy by the user may legitimately move this record to the top.
        if monitoring { lastChange = board.changeCount }
        status = success ? message : "拷贝失败，请重试"
    }

    func copyClip(_ id: UUID) {
        guard active else { return }
        expire()
        guard let clip = clips.first(where: { $0.id == id }) else {
            status = "记录已过期或移除"
            return
        }
        didWrite(board.write(clip.payload), message: "已拷贝，请在目标应用粘贴")
    }

    func toggleFavorite(_ id: UUID) {
        guard active || isDemo else { return }
        expire()
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].favorite.toggle()
        status = clips[index].favorite ? "已收藏，到期仍会清理" : "已取消收藏"
    }

    func removeClip(_ id: UUID) {
        guard active || isDemo else { return }
        clips.removeAll { $0.id == id }
        status = "已移除记录"
        scheduleExpiry()
    }

    func clearClips() {
        guard active || isDemo else { return }
        clips.removeAll()
        status = "已清空历史"
        scheduleExpiry()
    }

    func matches(_ query: String, favoritesOnly: Bool) -> [ClipRecord] {
        matches(query, favoritesOnly: favoritesOnly, kind: nil)
    }

    func matches(_ query: String, favoritesOnly: Bool, kind: ClipKind?) -> [ClipRecord] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cutoff = now().addingTimeInterval(-Double(retentionMinutes * 60))
        return clips.filter { record in
            guard record.createdAt > cutoff, !favoritesOnly || record.favorite,
                  kind == nil || record.kind == kind else { return false }
            if keyword.isEmpty { return true }
            let fullText: String
            switch record.payload {
            case .text(let value): fullText = value
            case .png: fullText = record.preview
            }
            return fullText.localizedStandardContains(keyword)
        }
    }

    /// A pending confirmation holds only these tokens, never the copied payload.
    func removeClipRevisions(_ revisions: Set<UUID>) {
        guard active || isDemo else { return }
        expire()
        let before = clips.count
        if !revisions.isEmpty { clips.removeAll { revisions.contains($0.revision) } }
        scheduleExpiry()
        status = removalStatus(before - clips.count, expected: revisions.count, files: false)
    }

    private func removalStatus(_ removed: Int, expected: Int, files: Bool) -> String {
        let noun = files ? "项引用，原件保留" : "条记录"
        let suffix = removed < expected ? "，已跳过变化项" : ""
        return "已移除 \(removed) \(noun)" + suffix
    }

    func excludeApp(_ bundleID: String) {
        guard !privacyBlocked, active || isDemo else { return }
        guard let id = TransferPolicy.bundleID(bundleID) else { status = "请输入有效的应用 Bundle ID"; return }
        guard !TransferPolicy.excludes(id, custom: excludedApps) else { status = "该应用已排除"; return }
        guard excludedApps.count < 64 else { status = "最多排除 64 个应用"; return }
        excludedApps.append(id)
        persistPreferences()
        status = "已排除该应用，已有记录不变"
    }

    func includeApp(_ bundleID: String) {
        guard !privacyBlocked, active || isDemo, let id = TransferPolicy.bundleID(bundleID) else { return }
        excludedApps.removeAll { $0 == id }
        persistPreferences()
        status = "已移出排除列表"
    }

    // MARK: Retention also applies to favorites and the isolated real session.

    func setRetention(_ minutes: Int) {
        guard !privacyBlocked, active || isDemo, [15, 60, 1440].contains(minutes) else { return }
        expire()
        retentionMinutes = minutes
        persistPreferences()
        expire()
        scheduleExpiry()
        status = "已按保留时间清理，含收藏"
    }

    func expire() {
        let date = now()
        let cutoff = date.addingTimeInterval(-Double(retentionMinutes * 60))
        if clips.contains(where: { $0.createdAt <= cutoff }) {
            clips.removeAll { $0.createdAt <= cutoff }
        }
        if let minutes = suspended?.retention {
            let limit = date.addingTimeInterval(-Double(minutes * 60))
            suspended?.clips.removeAll { $0.createdAt <= limit }
        }
    }

    private func scheduleExpiry(force: Bool = false) {
        guard started else { return }
        var dates = clips.map { $0.createdAt.addingTimeInterval(Double(retentionMinutes * 60)) }
        if let session = suspended {
            dates += session.clips.map { $0.createdAt.addingTimeInterval(Double(session.retention * 60)) }
        }
        let earliest = dates.min()
        guard force || earliest != expiryDeadline else { return }
        expiryTask?.cancel()
        expiryTask = nil
        expiryDeadline = earliest
        guard let deadline = earliest else { clockObserver = nil; return }
        if clockObserver == nil {
            clockObserver = NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in
                    guard let self, self.started else { return }
                    self.expire()
                    self.scheduleExpiry(force: true)
                }
        }
        let delay = max(0.1, deadline.timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self, self.started else { return }
            self.expire()
            self.scheduleExpiry(force: true)
        }
    }

    // MARK: Local file references

    func matchingFiles(_ query: String, filter: ShelfFilter) -> [ShelfEntry] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return files.filter { entry in
            switch filter {
            case .all: break
            case .files: guard !entry.isDirectory else { return false }
            case .folders: guard entry.isDirectory else { return false }
            case .unavailable: guard !entry.available else { return false }
            }
            return keyword.isEmpty || entry.url.lastPathComponent.localizedStandardContains(keyword)
        }
    }

    func removeFileRevisions(_ revisions: Set<UUID>) {
        guard active || isDemo else { return }
        let before = files.count
        // Revalidate only the selected real references. A missing file can
        // have been replaced even when both snapshots say "unavailable".
        if !revisions.isEmpty {
            files = files.compactMap { entry in
                guard revisions.contains(entry.revision) else { return entry }
                let current = isDemo ? entry : entry.refreshed()
                return current.revision == entry.revision ? nil : current
            }
        }
        status = removalStatus(before - files.count, expected: revisions.count, files: true)
    }

    func addFiles(_ urls: [URL]) {
        guard active, !urls.isEmpty else { return }
        refreshFiles()
        var kept = files
        var identities = Set(files.filter(\.available).compactMap(\.identity))
        var added: [ShelfEntry] = []
        for url in urls.prefix(256) {
            guard let entry = ShelfEntry.reference(url), let identity = entry.identity,
                  !identities.contains(identity) else { continue }
            // Re-adding is explicit consent for the new object. Give it a fresh ID
            // so an old selection or a drag that began earlier cannot export it.
            if let old = kept.firstIndex(where: { !$0.available && $0.url.path == entry.url.path }) {
                kept.remove(at: old)
            }
            guard kept.count + added.count < TransferPolicy.maxFiles else { continue }
            identities.insert(identity)
            added.append(entry)
        }
        files = added + kept
        if added.count == urls.count { status = "已添加 \(added.count) 项引用" }
        else if files.count == TransferPolicy.maxFiles { status = "已达 64 项上限，请先移除部分引用" }
        else { status = "新增 \(added.count) 项，重复或无效引用已跳过" }
    }

    func refreshFiles() {
        guard active else { return }
        let checked = files.map { $0.refreshed() }
        if !files.elementsEqual(checked, by: { $0.revision == $1.revision }) { files = checked }
    }

    private func resolveFiles(_ ids: [UUID]) -> (urls: [URL], skipped: Int) {
        refreshFiles()
        let valid = Dictionary(uniqueKeysWithValues: files.filter(\.available).map { ($0.id, $0.url) })
        var seen = Set<UUID>()
        let urls = ids.compactMap { seen.insert($0).inserted ? valid[$0] : nil }
        return (urls, seen.count - urls.count)
    }

    func dragURLs(_ ids: [UUID]) -> [URL] {
        guard active, !ids.isEmpty else {
            status = isDemo ? "演示引用不能拖出" : "没有可拖出的文件"
            return []
        }
        let (urls, skipped) = resolveFiles(ids)
        guard skipped == 0 else {
            status = "选择包含失效引用，请重新添加或取消选择"
            return []
        }
        if !status.isEmpty { status = "" }
        return urls
    }

    func copyFiles(_ ids: [UUID]) {
        guard active, !ids.isEmpty else { return }
        let (urls, skipped) = resolveFiles(ids)
        guard !urls.isEmpty else { status = "没有可拷贝的有效引用"; return }
        let suffix = skipped > 0 ? "，跳过 \(skipped) 项失效引用" : ""
        didWrite(board.writeFiles(urls), message: "已拷贝 \(urls.count) 项引用" + suffix)
    }

    func revealFile(_ id: UUID) {
        guard active else { return }
        refreshFiles()
        guard let file = files.first(where: { $0.id == id && $0.available }) else {
            status = "引用失效，请重新添加"
            return
        }
        status = ""
        reveal(file.url)
    }

    func removeFile(_ id: UUID) {
        guard active || isDemo else { return }
        files.removeAll { $0.id == id }
        status = "已移除引用，原件保留"
    }

    func clearFiles() {
        guard active || isDemo else { return }
        files.removeAll()
        status = "已清空引用，原件保留"
    }

    static func selfTest() -> [String] {
        let model = TransferModel()
        model.setDemo(true)
        guard Set(model.clips.map(\.kind)) == Set(ClipKind.allCases),
              let sample = model.matches("mint", favoritesOnly: true, kind: .code).first,
              !model.matches("设计", favoritesOnly: false, kind: .text).isEmpty,
              !model.matchingFiles("设计", filter: .folders).isEmpty,
              !model.matchingFiles("", filter: .unavailable).isEmpty
        else { return ["中转演示数据异常"] }
        model.toggleFavorite(sample.id)
        model.removeClipRevisions([sample.revision])
        guard model.clips.contains(where: { $0.id == sample.id && !$0.favorite }) else {
            return ["中转确认误删已变更记录"]
        }
        model.setDemo(false)
        guard model.clips.isEmpty, model.files.isEmpty, !model.monitoring else { return ["中转演示未清理"] }
        return []
    }
}
