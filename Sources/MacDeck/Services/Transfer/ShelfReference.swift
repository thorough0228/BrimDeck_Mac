import Foundation
import Darwin

struct ShelfEntry: Identifiable {
    let id: UUID
    let url: URL
    let isDirectory: Bool
    private(set) var available: Bool
    let identity: Identity?
    private var observed: Identity?
    private(set) var revision = UUID()

    struct Identity: Hashable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: time_t
        let birthNanos: Int
    }

    init(id: UUID, url: URL, isDirectory: Bool, available: Bool, identity: Identity? = nil) {
        self.id = id
        self.url = url
        self.isDirectory = isDirectory
        self.available = available
        self.identity = identity
        self.observed = identity
    }

    func invalidatingSnapshot() -> ShelfEntry {
        var entry = self
        entry.revision = UUID()
        return entry
    }

    /// Metadata only. Never enumerate folders, open files or follow a final symlink.
    private static func inspect(_ path: String) -> (identity: Identity, directory: Bool)? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFREG else { return nil }
        var volume = statfs()
        guard statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return nil }
        let identity = Identity(device: info.st_dev, inode: info.st_ino,
                                birthSeconds: info.st_birthtimespec.tv_sec, birthNanos: info.st_birthtimespec.tv_nsec)
        return (identity, kind == S_IFDIR)
    }

    static func reference(_ url: URL) -> ShelfEntry? {
        guard url.isFileURL, (url.host ?? "").isEmpty, url.query == nil, url.fragment == nil,
              url.path.hasPrefix("/"), !url.path.utf8.contains(0) else { return nil }
        let path = url.standardized.path
        guard let info = inspect(path) else { return nil }
        return ShelfEntry(id: UUID(), url: URL(fileURLWithPath: path, isDirectory: info.directory),
                          isDirectory: info.directory, available: true, identity: info.identity)
    }

    func refreshed() -> ShelfEntry {
        var entry = self
        guard let identity else { return self }
        let current = Self.inspect(url.path)
        entry.observed = current?.identity
        entry.available = entry.observed == identity && current?.directory == isDirectory
        if entry.observed != observed || entry.available != available { entry.revision = UUID() }
        return entry
    }
}
