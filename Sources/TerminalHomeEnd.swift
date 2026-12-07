import Foundation
import Darwin

enum TerminalShell: String, CaseIterable {
    case zsh, bash, fish

    var name: String { self == .bash ? "Bash" : rawValue }

    static var loginShell: Self? {
        guard let account = getpwuid(getuid()), let shell = account.pointee.pw_shell else { return nil }
        return Self(rawValue: URL(fileURLWithPath: String(cString: shell)).lastPathComponent)
    }

    func configurationFile(in home: URL, environment: [String: String]) -> URL {
        func absolutePath(_ value: String?) -> URL? {
            guard let value, value.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: value)
        }
        switch self {
        case .zsh: return (absolutePath(environment["ZDOTDIR"]) ?? home).appendingPathComponent(".zshrc")
        case .bash: return absolutePath(environment["INPUTRC"]) ?? home.appendingPathComponent(".inputrc")
        case .fish: return (absolutePath(environment["XDG_CONFIG_HOME"]) ?? home.appendingPathComponent(".config"))
            .appendingPathComponent("fish/config.fish")
        }
    }
}

private enum TerminalNavigationKeys {
    static let applicationHome = "\u{1B}OH"
    static let applicationEnd = "\u{1B}OF"

    static let bindings = [
        ("\\e[H", "beginning-of-line"), ("\\e[F", "end-of-line"),
        ("\\eOH", "beginning-of-line"), ("\\eOF", "end-of-line"),
        ("\\e[1~", "beginning-of-line"), ("\\e[4~", "end-of-line"),
        ("\\e[7~", "beginning-of-line"), ("\\e[8~", "end-of-line"),
    ]
}

struct TerminalHomeEnd {
    enum Status { case missing, installed, updateAvailable }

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

    private enum Ownership: String, CaseIterable {
        case existing = "", created = " (created file)", inheritsInputrc = " (created file with system defaults)"
        var createdFile: Bool { self != .existing }
    }

    static var block: Data { section(for: .zsh, ownership: .existing) }

    private static func section(for shell: TerminalShell, ownership: Ownership) -> Data {
        let label = "Keymap Like Windows \(shell.rawValue) Home/End"
        let bindings = TerminalNavigationKeys.bindings
        var lines = ["# BEGIN \(label)\(ownership.rawValue)"]
        if ownership == .inheritsInputrc { lines.append("$include /etc/inputrc") }
        switch shell {
        case .zsh:
            lines += ["# These bindings apply while zsh is editing a command line.",
                      "if [[ -o interactive && -o zle && ${TERM:-dumb} != dumb ]]; then"]
            lines += bindings.map { "    bindkey -M main $'\($0.0)' \($0.1)" }
            lines.append("fi")
        case .bash:
            // Restrict Readline settings to Bash. Cover both editing modes and
            // return to the mode's normal map after preparing the bindings.
            lines.append("$if Bash")
            for keymap in ["emacs-standard", "vi-command", "vi-insert"] {
                lines.append("set keymap \(keymap)")
                lines += bindings.map { "\"\($0.0)\": \($0.1)" }
            }
            lines += ["$if mode=emacs", "set keymap emacs-standard", "$endif", "$endif"]
        case .fish:
            lines.append("if status is-interactive")
            for mode in ["default", "insert"] {
                lines += bindings.map { sequence, action in
                    let escaped = sequence.replacingOccurrences(of: "[", with: "\\[")
                    return "    bind --user -M \(mode) \(escaped) \(action)"
                }
            }
            lines.append("end")
        }
        lines += ["# END \(label)", ""]
        return Data(lines.joined(separator: "\n").utf8)
    }

    let paths: Paths
    let startupFile: URL
    let shell: TerminalShell
    private let home: URL

    init(paths: Paths, home: URL = FileManager.default.homeDirectoryForCurrentUser,
         shell: TerminalShell = .zsh, startupFile: URL? = nil, environment: [String: String] = [:]) {
        self.paths = paths
        self.home = home.resolvingSymlinksInPath()
        self.shell = shell
        self.startupFile = startupFile ?? shell.configurationFile(in: home, environment: environment)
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
                let replacement = install ? Data([10]) + Self.section(for: shell, ownership: existing.ownership) : Data()
                updated.replaceSubrange(range, with: replacement)
            } else if install {
                let useSystemInputrc = shell == .bash && startupFile.lastPathComponent == ".inputrc" &&
                    FileManager.default.isReadableFile(atPath: "/etc/inputrc")
                let ownership: Ownership = previous != nil ? .existing : (useSystemInputrc ? .inheritsInputrc : .created)
                updated.append(Data([10]) + Self.section(for: shell, ownership: ownership))
            }
            let removeFile = !install && existing.ownership.createdFile && updated.isEmpty
            if !install && existing.ownership == .inheritsInputrc && !removeFile {
                // The now user-maintained file still replaces Readline's fallback.
                updated = Data("$include /etc/inputrc\n".utf8) + updated
            }

            if !removeFile { try validate(updated) }

            if let previous {
                let backups = paths.root.appendingPathComponent("Shell Backups", isDirectory: true)
                try Disk.atomic(previous.0, to: backups.appendingPathComponent("\(shell.rawValue)-\(UUID().uuidString).backup"))
            }
            let recheck = {
                let live = try Disk.read(target)
                guard try resolvedFile() == target, live?.0 == previous?.0, live?.1 == previous?.1 else {
                    throw KLFailure("\(startupFile.lastPathComponent) changed while preparing the update. Try again.")
                }
            }
            if removeFile {
                try recheck()
                try Disk.removeOwned(target)
            } else {
                try Disk.atomic(updated, to: target, mode: previous?.1 ?? 0o600,
                                preserveMetadata: true, beforeCommit: recheck)
            }
            guard try Disk.read(target)?.0 == (removeFile ? nil : updated) else {
                throw KLFailure("The \(shell.name) update could not be verified. Keep the shell backup.")
            }
            return install ? .installed : .missing
        }
    }

    private func validate(_ data: Data) throws {
        let scratch = paths.root.appendingPathComponent("shell-check-\(UUID().uuidString)")
        try Disk.atomic(data, to: scratch)
        defer { try? Disk.removeOwned(scratch) }
        let check: CommandResult
        switch shell {
        case .zsh: check = try command("/bin/zsh", ["-f", "-n", scratch.path])
        case .bash:
            check = try command("/usr/bin/env", ["-u", "BASH_ENV", "-u", "ENV", "INPUTRC=/dev/null", "/bin/bash", "--noprofile", "--norc", "-c",
                                                    "set -o emacs; bind -f \"$1\"", "keymap-readline", scratch.path])
        case .fish:
            let locations = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
            guard let binary = locations.first(where: FileManager.default.isExecutableFile(atPath:)) else { return }
            check = try command(binary, ["--no-config", "--no-execute", scratch.path])
        }
        guard check.status == 0, shell != .bash || check.stderr.isEmpty else {
            throw KLFailure("\(shell.name) could not parse the resulting configuration. The file was kept unchanged.")
        }
    }

    private func resolvedFile() throws -> URL {
        let target = startupFile.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(home.path + "/") else {
            throw KLFailure("Choose a \(shell.name) configuration file inside your home folder.")
        }
        return target
    }

    private func locateBlock(_ bytes: Data) throws -> (status: Status, range: Range<Data.Index>?, ownership: Ownership) {
        // Match complete markers, then require content we have actually shipped.
        let markers = ["# BEGIN Keymap Like Windows ", "# END Keymap Like Windows "].map { Data($0.utf8) }
        guard markers.contains(where: { bytes.range(of: $0) != nil }) else { return (.missing, nil, .existing) }

        var candidates = Ownership.allCases.map { (Self.section(for: shell, ownership: $0), Status.installed, $0) }
        if shell == .zsh { candidates.append((Self.previousBlock, .updateAvailable, .existing)) }
        for (content, status, ownership) in candidates {
            if let match = bytes.range(of: content), match.lowerBound == bytes.startIndex || bytes[match.lowerBound - 1] == 10 {
                let remainder = bytes[..<match.lowerBound] + bytes[match.upperBound...]
                if markers.allSatisfy({ remainder.range(of: $0) == nil }) {
                    let start = match.lowerBound > bytes.startIndex ? match.lowerBound - 1 : match.lowerBound
                    return (status, start..<match.upperBound, ownership)
                }
            }
        }
        throw KLFailure("\(startupFile.lastPathComponent) contains a changed or duplicate Keymap Like Windows block. Review those lines before updating it in the app.")
    }
}

enum AppleTerminalProfile {
    static let name = "Keymap Like Windows Home End"

    static func data(basicSettings: [String: Any], keys defaultKeys: [String: String]) throws -> Data {
        var settings = basicSettings
        var keys = defaultKeys
        keys["F729"] = TerminalNavigationKeys.applicationHome
        keys["F72B"] = TerminalNavigationKeys.applicationEnd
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
