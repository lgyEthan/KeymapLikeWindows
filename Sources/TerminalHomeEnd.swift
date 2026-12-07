import Foundation

struct TerminalHomeEnd {
    enum Status { case missing, installed, updateAvailable }

    private static let start = "# BEGIN Keymap Like Windows iTerm2 Home/End"
    private static let end = "# END Keymap Like Windows iTerm2 Home/End"
    private static let newStart = "# BEGIN Keymap Like Windows zsh Home/End"
    private static let newEnd = "# END Keymap Like Windows zsh Home/End"

    private static let previousBlock = Data((#"""
    # BEGIN Keymap Like Windows iTerm2 Home/End
    # Bind iTerm's native Home/End in zsh's line editor.
    if [[ -o interactive && ${TERM_PROGRAM:-} == iTerm.app ]]; then
        bindkey -M main $'\e[H' beginning-of-line
        bindkey -M main $'\e[F' end-of-line
        bindkey -M main $'\eOH' beginning-of-line
        bindkey -M main $'\eOF' end-of-line
    fi
    # END Keymap Like Windows iTerm2 Home/End
    """# + "\n").utf8)

    static let block = Data((#"""
    # BEGIN Keymap Like Windows zsh Home/End
    # These bindings apply while zsh is editing a command line.
    if [[ -o interactive && -o zle && ${TERM:-dumb} != dumb ]]; then
        bindkey -M main $'\e[H' beginning-of-line
        bindkey -M main $'\e[F' end-of-line
        bindkey -M main $'\eOH' beginning-of-line
        bindkey -M main $'\eOF' end-of-line
        bindkey -M main $'\e[1~' beginning-of-line
        bindkey -M main $'\e[4~' end-of-line
        bindkey -M main $'\e[7~' beginning-of-line
        bindkey -M main $'\e[8~' end-of-line
    fi
    # END Keymap Like Windows zsh Home/End
    """# + "\n").utf8)

    let paths: Paths
    let startupFile: URL
    private let home: URL

    init(paths: Paths, home: URL = FileManager.default.homeDirectoryForCurrentUser, startupFile: URL? = nil) {
        self.paths = paths
        self.home = home.resolvingSymlinksInPath()
        self.startupFile = startupFile ?? home.appendingPathComponent(".zshrc")
    }

    func status() throws -> Status {
        try Store(paths).withLock {
            try locateBlock(Disk.read(resolvedFile())?.0 ?? Data()).status
        }
    }

    @discardableResult func setInstalled(_ install: Bool) throws -> Status {
        try Store(paths).withLock {
            let target = try resolvedFile()
            let previous = try Disk.read(target)
            let original = previous?.0 ?? Data()
            let existing = try locateBlock(original)
            if (install && existing.status == .installed) || (!install && existing.status == .missing) { return existing.status }

            var updated = original
            if let range = existing.range {
                updated.replaceSubrange(range, with: install ? Self.managedBlock : Data())
            } else if install {
                updated.append(Self.managedBlock)
            }

            let scratch = paths.root.appendingPathComponent("zsh-check-\(UUID().uuidString)")
            try Disk.atomic(updated, to: scratch)
            defer { try? Disk.removeOwned(scratch) }
            let check = try command("/bin/zsh", ["-f", "-n", scratch.path])
            guard check.status == 0 else { throw KLFailure("zsh could not parse the resulting .zshrc. The file was kept unchanged.") }

            if let previous {
                let backups = paths.root.appendingPathComponent("Shell Backups", isDirectory: true)
                try Disk.atomic(previous.0, to: backups.appendingPathComponent("zshrc-\(UUID().uuidString).backup"))
            }
            try Disk.atomic(updated, to: target, mode: previous?.1 ?? 0o600, preserveMetadata: true) {
                let live = try Disk.read(target)
                guard try resolvedFile() == target, live?.0 == previous?.0, live?.1 == previous?.1 else {
                    throw KLFailure(".zshrc changed while preparing the update. Try again.")
                }
            }
            guard try Disk.read(target)?.0 == updated else { throw KLFailure("The .zshrc update could not be verified. Keep the shell backup.") }
            return install ? .installed : .missing
        }
    }

    private static var managedBlock: Data { Data([10]) + block }

    private func resolvedFile() throws -> URL {
        let target = startupFile.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(home.path + "/") else {
            throw KLFailure("Choose a .zshrc file inside your home folder.")
        }
        return target
    }

    private func locateBlock(_ bytes: Data) throws -> (status: Status, range: Range<Data.Index>?) {
        // Match complete markers, then require content we have actually shipped.
        let markers = [Self.start, Self.end, Self.newStart, Self.newEnd].map { Data($0.utf8) }
        let present = markers.enumerated().filter { bytes.range(of: $0.element) != nil }
        guard !present.isEmpty else { return (.missing, nil) }

        let current = present.map(\.offset) == [2, 3]
        let previous = present.map(\.offset) == [0, 1]
        if current || previous {
            let content = current ? Self.block : Self.previousBlock
            if let match = bytes.range(of: content), match.lowerBound == bytes.startIndex || bytes[match.lowerBound - 1] == 10 {
                let remainder = bytes[..<match.lowerBound] + bytes[match.upperBound...]
                if markers.allSatisfy({ remainder.range(of: $0) == nil }) {
                    let start = match.lowerBound > bytes.startIndex ? match.lowerBound - 1 : match.lowerBound
                    return (current ? .installed : .updateAvailable, start..<match.upperBound)
                }
            }
        }
        throw KLFailure(".zshrc contains a changed or duplicate Keymap Like Windows block. Review those lines before updating it in the app.")
    }
}

enum AppleTerminalProfile {
    static let name = "Keymap Like Windows Home End"

    static func data(basicSettings: [String: Any], keys defaultKeys: [String: String]) throws -> Data {
        var settings = basicSettings
        var keys = defaultKeys
        keys["F729"] = "\u{1B}OH"
        keys["F72B"] = "\u{1B}OF"
        settings["name"] = name
        settings["type"] = "Window Settings"
        settings["keyMapBoundKeys"] = keys
        return try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
    }

    static func write(in paths: Paths, terminalBundle: URL) throws -> URL {
        let resources = terminalBundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        let basic = resources.appendingPathComponent("Initial Settings/Basic.terminal")
        let keyMappings = resources.appendingPathComponent("keyMappings.plist")
        let settings = try PropertyListSerialization.propertyList(from: Data(contentsOf: basic), format: nil)
        let keys = try PropertyListSerialization.propertyList(from: Data(contentsOf: keyMappings), format: nil)
        guard let settings = settings as? [String: Any], let keys = keys as? [String: String] else {
            throw KLFailure("Could not read the built-in macOS Terminal profile.")
        }
        let profile = paths.root.appendingPathComponent(name).appendingPathExtension("terminal")
        try Disk.atomic(data(basicSettings: settings, keys: keys), to: profile)
        return profile
    }
}
