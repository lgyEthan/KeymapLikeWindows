import Foundation
import Darwin
import CryptoKit

// No user-system paths are hardcoded in the engine; tests pass a temporary root.
struct Paths {
    let root: URL
    let bindings: URL
    let legacyRoot: URL?
    let legacyLoL: URL?
    static func user() -> Paths {
        let lib = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        let support = lib.appendingPathComponent("Application Support", isDirectory: true)
        return Paths(root: support.appendingPathComponent("KeymapLikeWindows", isDirectory: true),
                     bindings: lib.appendingPathComponent("KeyBindings/DefaultKeyBinding.dict"),
                     legacyRoot: support.appendingPathComponent("keymap_like_windows"), legacyLoL: support.appendingPathComponent("lol-mode"))
    }
    var state: URL { root.appendingPathComponent("state.json") }
    var mirror: URL { root.appendingPathComponent("state.mirror.json") }
    var marker: URL { root.appendingPathComponent("installation-id") }
    var audioStatus: URL { root.appendingPathComponent("audio-status.json") }
    var agentStatus: URL { root.appendingPathComponent("agent-status.json") }
    var agentLock: URL { root.appendingPathComponent("agent.lock") }
    var keyboardResetBackups: URL { root.appendingPathComponent("Keyboard Reset Backups", isDirectory: true) }
}

enum Disk {
    static func info(_ url: URL) throws -> stat? {
        var value = stat()
        if lstat(url.path, &value) == 0 { return value }
        if errno == ENOENT { return nil }
        throw KLFailure("Cannot inspect \(url.lastPathComponent): \(String(cString: strerror(errno))).")
    }
    static func directory(_ url: URL, create: Bool, mode: Int = 0o700) throws {
        if let s = try info(url) {
            guard (s.st_mode & S_IFMT) == S_IFDIR, s.st_uid == getuid() else {
                throw KLFailure("Refusing a non-owned or symlinked directory: \(url.lastPathComponent).")
            }
        } else if create {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: mode])
            try directory(url, create: false, mode: mode)
        }
    }
    static func read(_ url: URL, maximum: Int = 32 * 1024 * 1024) throws -> (Data, UInt16)? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd == -1 {
            if errno == ENOENT { return nil }
            throw KLFailure("Cannot open \(url.lastPathComponent) safely: \(String(cString: strerror(errno))).")
        }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(),
              s.st_nlink == 1, s.st_size >= 0, s.st_size <= maximum else { throw KLFailure("Unsafe or oversized file: \(url.lastPathComponent).") }
        var data = Data(); var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n == 0 { break }
            if n < 0 { if errno == EINTR { continue }; throw KLFailure("Read failed: \(url.lastPathComponent).") }
            guard data.count + n <= maximum else { throw KLFailure("File grew beyond its safe limit.") }
            data.append(contentsOf: buffer.prefix(n))
        }
        return (data, UInt16(s.st_mode & 0o777))
    }
    static func atomic(_ data: Data, to url: URL, mode: UInt16 = 0o600,
                       preserveMetadata: Bool = false, beforeCommit: () throws -> Void = {}) throws {
        let parent = url.deletingLastPathComponent()
        try directory(parent, create: true)
        if let s = try info(url) {
            guard (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(), s.st_nlink == 1 else { throw KLFailure("Refusing to replace \(url.lastPathComponent).") }
        }
        var template = Array(parent.appendingPathComponent(".klw-XXXXXX").path.utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { throw KLFailure("Cannot create an atomic recovery file.") }
        let temporary = String(cString: template)
        defer { close(fd); unlink(temporary) }
        if preserveMetadata, try info(url) != nil {
            let original = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard original >= 0 else { throw KLFailure("Cannot read file metadata: \(url.lastPathComponent).") }
            defer { close(original) }
            var metadata = stat()
            guard fstat(original, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
                  metadata.st_uid == getuid(), metadata.st_nlink == 1,
                  fcopyfile(original, fd, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else {
                throw KLFailure("Cannot preserve file metadata: \(url.lastPathComponent).")
            }
        }
        guard fchmod(fd, mode_t(mode & 0o777)) == 0 else { throw KLFailure("Cannot protect recovery file permissions.") }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw KLFailure("Recovery file write failed.") }
                offset += n
            }
        }
        try beforeCommit()
        guard fsync(fd) == 0, rename(temporary, url.path) == 0 else { throw KLFailure("Recovery file commit failed: \(url.lastPathComponent).") }
        let dirFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if dirFD >= 0 { defer { close(dirFD) }; _ = fsync(dirFD) }
    }
    static func removeOwned(_ url: URL) throws {
        guard let s = try info(url) else { return }
        guard (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(), s.st_nlink == 1 else { throw KLFailure("Refusing to remove \(url.lastPathComponent).") }
        guard unlink(url.path) == 0 else { throw KLFailure("Could not remove \(url.lastPathComponent).") }
    }
}

// Hash the actual stored bytes, rather than re-encoding a decoded dictionary.
// OS updates may change JSON escaping or numeric formatting; those must not
// invalidate an otherwise intact recovery journal.
struct Envelope: Codable { let payload: Data; let sha256: String }

final class Store {
    let paths: Paths
    init(_ paths: Paths) { self.paths = paths }
    static func canonical<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func envelope(_ journal: Journal) throws -> Data {
        let payload = try canonical(journal)
        return try canonical(Envelope(payload: payload, sha256: digest(payload)))
    }
    func withLock<T>(_ body: () throws -> T) throws -> T {
        try Disk.directory(paths.root, create: true)
        let path = paths.root.appendingPathComponent("lock")
        let fd = open(path.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw KLFailure("Cannot lock the mode journal.") }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(), s.st_nlink == 1 else { throw KLFailure("Unsafe mode lock.") }
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, ProcessInfo.processInfo.systemUptime < deadline else { throw KLFailure("Another mode transition is still running. Please wait.") }
            usleep(100_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
    func installation(create: Bool) throws -> String {
        if let (data, _) = try Disk.read(paths.marker, maximum: 1024), let text = String(data: data, encoding: .utf8), UUID(uuidString: text) != nil { return text }
        if try Disk.info(paths.marker) != nil || Disk.info(paths.state) != nil || Disk.info(paths.mirror) != nil || Disk.info(paths.root.appendingPathComponent("backups")) != nil {
            throw KLFailure("Installation marker or recovery state is damaged. No settings were changed.")
        }
        guard create else { throw KLFailure("Open the app to initialize it first.") }
        let id = UUID().uuidString
        // If initialization is interrupted before both copies exist, fail
        // closed instead of mistaking a lost journal for a fresh install.
        try Disk.atomic(Data(id.utf8), to: paths.marker)
        var initial = Journal(installation: id)
        try save(&initial, installation: id)
        return id
    }
    func load(create: Bool = false) throws -> Journal {
        let installation = try installation(create: create)
        var valid: [Journal] = []
        for path in [paths.state, paths.mirror] {
            do {
                guard let (bytes, _) = try Disk.read(path) else { continue }
                let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
                guard envelope.sha256 == Store.digest(envelope.payload) else { continue }
                let journal = try JSONDecoder().decode(Journal.self, from: envelope.payload)
                try journal.validate(installation: installation)
                valid.append(journal)
            } catch { continue }
        }
        valid.sort { $0.revision > $1.revision }
        guard let newest = valid.first else { throw KLFailure("Both recovery journals are missing or damaged. Keep the backups; no settings were changed.") }
        if valid.count == 2, valid[1].revision == newest.revision, valid[1] != newest { throw KLFailure("Recovery journals disagree. No settings were guessed.") }
        // The unreleased draft initially defaulted Home/End to false. Change
        // only an untouched, freshly created Original-mode journal. An
        // explicit saved choice (including opting out) is never overwritten.
        if create, newest.revision == 1, newest.mode == .off, newest.phase == .stable,
           !newest.ownsSettings, newest.options == Options(homeEnd: false) {
            var initial = newest
            initial.options.homeEnd = true
            try save(&initial, installation: installation)
            return initial
        }
        return newest
    }
    func save(_ value: inout Journal, installation: String? = nil) throws {
        let id: String = try installation ?? self.installation(create: false)
        value.options.shortcut = false
        value.activeOptions.shortcut = false
        value.returnMode = .off
        try value.validate(installation: id)
        guard value.revision < UInt64.max else { throw KLFailure("Recovery journal revision exhausted.") }
        value.revision += 1
        let data = try Store.envelope(value)
        try Disk.atomic(data, to: paths.state)
        try Disk.atomic(data, to: paths.mirror)
    }
    func archive(_ value: Journal) throws {
        guard value.ownsSettings else { return }
        let directory = paths.root.appendingPathComponent("backups", isDirectory: true)
        try Disk.directory(directory, create: true)
        let name = "rev-\(value.revision)-\(UUID().uuidString).json"
        try Disk.atomic(Store.envelope(value), to: directory.appendingPathComponent(name))
    }
}

struct BindingFile {
    let path: URL
    static let maxSize = 8 * 1024 * 1024
    static func entries(_ snapshot: BindingSnapshot) throws -> [String: Any] {
        guard let data = snapshot.data else { return [:] }
        guard data.count <= maxSize, let mode = snapshot.mode, mode <= 0o777 else { throw KLFailure("Invalid saved KeyBindings file.") }
        // Foundation accepts XML, binary, and the historic OpenStep dictionary.
        guard let value = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            throw KLFailure("DefaultKeyBinding.dict is not a valid dictionary. The file was kept unchanged.")
        }
        return value
    }
    static func encoded(_ entries: [String: Any], mode: UInt16) throws -> BindingSnapshot {
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
        guard data.count <= maxSize else { throw KLFailure("KeyBindings file exceeds the safe size limit.") }
        return BindingSnapshot(data: data, mode: mode)
    }
    func snapshot(validatingDictionary: Bool = true) throws -> BindingSnapshot {
        try Disk.directory(path.deletingLastPathComponent(), create: false)
        guard let (data, mode) = try Disk.read(path, maximum: Self.maxSize) else { return .absent }
        let result = BindingSnapshot(data: data, mode: mode)
        if validatingDictionary { _ = try Self.entries(result) }
        return result
    }
    func write(_ value: BindingSnapshot, expected: BindingSnapshot, validatingDictionary: Bool = true) throws {
        guard try snapshot(validatingDictionary: validatingDictionary) == expected else {
            throw KLFailure("KeyBindings changed independently while preparing a write. Retry.")
        }
        if let data = value.data, let mode = value.mode {
            try Disk.atomic(data, to: path, mode: mode)
        } else { try Disk.removeOwned(path) }
        guard try snapshot() == value else { throw KLFailure("KeyBindings write was not verified. Recovery data was retained.") }
    }
    func matches() throws -> Bool {
        let live = try Self.entries(snapshot())
        return homeBindings.allSatisfy { live[$0.key] as? String == $0.value }
    }
    func plan() throws -> BindingOwner? {
        let original = try snapshot(); var entries = try Self.entries(original)
        let keys = homeBindings.keys.sorted().filter { entries[$0] as? String != homeBindings[$0] }
        guard !keys.isEmpty else { return nil }
        for key in keys { entries[key] = homeBindings[key] }
        return BindingOwner(before: original, after: try Self.encoded(entries, mode: original.mode ?? 0o600), keys: keys)
    }
    func restore(_ owner: BindingOwner) throws -> [String] {
        let current = try snapshot()
        if current == owner.before { return [] }
        if current == owner.after { try write(owner.before, expected: current); return [] }
        if !current.present { return ["KeyBindings was independently removed; it was not recreated."] }
        let old = try Self.entries(owner.before), installed = try Self.entries(owner.after)
        var live = try Self.entries(current); var changed = false, external = false
        for key in owner.keys {
            if live[key] as? String == installed[key] as? String {
                live[key] = old[key]; changed = true
            } else if !equalPlist(live[key], old[key]) { external = true }
        }
        if changed { try write(Self.encoded(live, mode: current.mode ?? 0o600), expected: current) }
        return external ? ["Independently edited Home/End bindings were preserved."] : []
    }
}

private func equalPlist(_ lhs: Any?, _ rhs: Any?) -> Bool {
    if lhs == nil || rhs == nil { return lhs == nil && rhs == nil }
    return (lhs as? NSObject)?.isEqual(rhs) == true
}
