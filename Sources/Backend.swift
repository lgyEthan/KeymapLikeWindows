import AppKit
import Foundation
import CoreFoundation
import CoreGraphics
import IOKit
import Darwin

struct AudioStatus: Codable {
    var token: String
    var running: Bool
    var state: String
    var output: String?
    var error: String?
    var pid: Int32?
}

// The backend knows the native setter was never called. A pending ownership
// record for this write must not be used to restore somebody else's mapping.
struct KeyboardWriteNotAttempted: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

protocol Backend: AnyObject {
    func checkConsole() throws
    func competingTools() throws -> [String]
    func modifierOverride() throws -> Bool
    func savedModifierMappings() throws -> [SavedModifierMapping]
    func clearSavedModifierMappings(expected: [SavedModifierMapping]) throws
    func keyboardEventHandlers() -> [String]?
    func bootID() throws -> String
    func keyboards() throws -> [Keyboard]
    func writeKeyboard(id: String, expected: KeyMap, desired: KeyMap) throws
    func preference(_ key: PrefKey) throws -> PrefValue?
    func writePreferences(_ updates: [PrefUpdate]) throws
    func refresh(_ domain: Domain) throws
    func linear() throws -> Int?
    func setLinear(_ value: Int) throws
    func magnet() throws -> String?
    func quitMagnet() throws
    func launchMagnet(_ path: String) throws
    func awdl() throws -> Bool?
    func setAWDL(_ up: Bool, authorized: Bool) throws
    func audioStatus() -> AudioStatus?
    func startAudio(_ token: String) throws
    func stopAudio(_ token: String) throws
}

struct CommandResult { let status: Int32; let stdout: String; let stderr: String }

// Used only for fixed system commands and the bundled optional output helper.
// No shell/user-provided command text or elevated background process.
func command(_ path: String, _ arguments: [String], timeout: TimeInterval = 15) throws -> CommandResult {
    let task = Process(), out = Pipe(), err = Pipe(), completion = DispatchSemaphore(value: 0)
    task.executableURL = URL(fileURLWithPath: path); task.arguments = arguments
    task.standardOutput = out; task.standardError = err; task.standardInput = FileHandle.nullDevice
    task.terminationHandler = { _ in completion.signal() }
    try task.run()
    guard completion.wait(timeout: .now() + timeout) == .success else {
        if task.isRunning { task.terminate() }
        throw KLFailure("\(URL(fileURLWithPath: path).lastPathComponent) timed out; any journal was retained.")
    }
    let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return CommandResult(status: task.terminationStatus, stdout: stdout, stderr: stderr)
}

enum KarabinerActivity {
    enum JobState {
        case running, inactive, unavailable

        init(_ output: CommandResult) {
            guard output.status == 0 else {
                self = output.stderr.contains("Could not find service") ? .inactive : .unavailable
                return
            }
            for line in output.stdout.split(separator: "\n") {
                let fields = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard fields.count == 2 else { continue }
                if fields == ["state", "running"] || (fields[0] == "pid" && (Int32(fields[1]) ?? 0) > 0) {
                    self = .running
                    return
                }
            }
            self = .inactive
        }
    }

    static func virtualKeyboardName(product: String?, manufacturer: String?) -> String? {
        guard let product, manufacturer == "pqrs.org" else { return nil }
        let names = ["Karabiner DriverKit VirtualHIDKeyboard", "Karabiner VirtualHIDKeyboard"]
        return names.contains { product == $0 || product.hasPrefix($0 + " ") } ? product : nil
    }

    static func conflict(virtualKeyboard: Result<String?, Error>, jobState: (String) -> JobState,
                         legacyGrabberRunning: () -> Bool, systemConfigurationExists: () -> Bool) -> String? {
        let quit = "Choose Quit Karabiner-Elements from its menu or Settings and try again. To remove it, use its built-in uninstaller."
        if case .success(let keyboard?) = virtualKeyboard {
            return "A Karabiner virtual keyboard is active (\(keyboard)). \(quit)"
        }

        let grabberLabels = ["org.pqrs.service.daemon.karabiner_grabber", "org.pqrs.karabiner.karabiner_grabber"]
        if let grabber = grabberLabels.first(where: { jobState("system/\($0)") == .running }) {
            return "Karabiner's remapping service is running (\(grabber)). \(quit)"
        }
        if legacyGrabberRunning() {
            return "Karabiner's remapping process is running (karabiner_grabber). \(quit)"
        }

        let coreLabels = ["org.pqrs.service.daemon.Karabiner-Core-Service-v3", "org.pqrs.service.daemon.Karabiner-Core-Service"]
        guard let core = coreLabels.first(where: { jobState("system/\($0)") == .running }) else { return nil }
        let consoleLabels = ["org.pqrs.service.agent.Karabiner-Console-User-Server-v3", "org.pqrs.service.agent.Karabiner-Console-User-Server"]
        let consoleStates = consoleLabels.map { jobState("gui/\(getuid())/\($0)") }
        if consoleStates.contains(.running) {
            return "Karabiner's remapping service is running (\(core)). \(quit)"
        }

        // Quit can leave the core daemon running without a console client.
        // A system-wide configuration can also drive it without that client.
        let uncertain = "Could not verify whether \(core) is remapping keys. \(quit)"
        if case .failure = virtualKeyboard { return uncertain }
        if consoleStates.contains(.unavailable) || systemConfigurationExists() { return uncertain }
        return nil
    }
}

final class SystemBackend: Backend {
    let paths: Paths
    let audioExecutable: URL
    private let magnetID = "com.crowdcafe.windowmagnet"
    init(paths: Paths) {
        self.paths = paths
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        audioExecutable = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Helpers/KeymapAudio")
    }

    func checkConsole() throws {
        guard KLActiveConsoleUser() else { throw KLFailure("Open the app in the active macOS desktop account. The background or managed session cannot be used to change system settings.") }
    }

    func competingTools() throws -> [String] {
        var conflicts: [String] = []
        if let conflict = KarabinerActivity.conflict(
            virtualKeyboard: Result { try karabinerVirtualKeyboard() },
            jobState: { service in
                guard let result = try? command("/bin/launchctl", ["print", service], timeout: 2) else { return .unavailable }
                return KarabinerActivity.JobState(result)
            },
            legacyGrabberRunning: {
                (try? command("/usr/bin/pgrep", ["-x", "karabiner_grabber"], timeout: 2).status) == 0
            },
            systemConfigurationExists: {
                let config = URL(fileURLWithPath: "/Library/Application Support/org.pqrs/config/karabiner.json")
                do { return try Disk.info(config) != nil }
                catch { return true }
            }
        ) {
            conflicts.append(conflict)
        }
        for (folder, isLoL) in [(paths.legacyLoL, true), (paths.legacyRoot, false)] {
            guard let folder = folder, try Disk.info(folder) != nil else { continue }
            // A separate installation's recovery journal remains untouched.
            // If it is missing or unreadable, do not assume it owns nothing.
            let names = isLoL ? ["state.json"] : ["state.json", "state.mirror.json"]
            var valid = true, seen = false
            for name in names {
                guard let (data, _) = try? Disk.read(folder.appendingPathComponent(name)),
                      let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let value = envelope["payload"] as? [String: Any] else { valid = false; continue }
                seen = true
                if isLoL {
                    if value["phase"] as? String != "normal" { valid = false }
                } else if value["mode"] as? String != "off" || value["phase"] as? String != "stable" ||
                            (value["owned"] as? [Any])?.isEmpty != true || (value["pending_hid"] != nil && !(value["pending_hid"] is NSNull)) {
                    valid = false
                }
            }
            if !seen || !valid { conflicts.append("The earlier \(isLoL ? "lol-mode" : "keymap_like_windows") installation may still own settings. Restore it with its own tool before switching modes here.") }
        }
        for label in ["local.lol-mode.hotkey", "local.keymap_like_windows.hotkey"] {
            if let result = try? command("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"]), result.status == 0 {
                conflicts.append("An older mode-switching login helper is registered. Disable it using its own normal workflow first.")
            }
        }
        return conflicts
    }

    private func karabinerVirtualKeyboard() throws -> String? {
        // A published HID device is different from a loaded DriverKit
        // extension or an idle virtual-device daemon.
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator)
        guard result == KERN_SUCCESS else { throw KLFailure("Cannot inspect active HID devices.") }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            let product = IORegistryEntryCreateCFProperty(service, "Product" as CFString, nil, 0)?.takeRetainedValue() as? String
            let manufacturer = IORegistryEntryCreateCFProperty(service, "Manufacturer" as CFString, nil, 0)?.takeRetainedValue() as? String
            if let keyboard = KarabinerActivity.virtualKeyboardName(product: product, manufacturer: manufacturer) {
                return keyboard
            }
        }
    }

    private func cfDomain(_ domain: Domain) -> CFString { domain == .global ? kCFPreferencesAnyApplication : domain.rawValue as CFString }
    private func cfHost(_ scope: HostScope) -> CFString { scope == .any ? kCFPreferencesAnyHost : kCFPreferencesCurrentHost }

    func modifierOverride() throws -> Bool {
        for setting in try savedModifierMappings() {
            guard let pairs = setting.value as? [[String: Any]] else {
                throw KLFailure("Unrecognized System Settings modifier preference.")
            }
            for pair in pairs {
                guard let source = pair["HIDKeyboardModifierMappingSrc"] as? NSNumber,
                      let destination = pair["HIDKeyboardModifierMappingDst"] as? NSNumber else {
                    throw KLFailure("Unrecognized saved modifier-key pair.")
                }
                if source != destination { return true }
            }
        }
        return false
    }

    func savedModifierMappings() throws -> [SavedModifierMapping] {
        var mappings: [SavedModifierMapping] = []
        let domain = kCFPreferencesAnyApplication
        for scope in HostScope.allCases {
            let host = cfHost(scope)
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, host) else {
                throw KLFailure("Cannot verify System Settings' modifier preferences.")
            }
            let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, host) as? [String] ?? []
            for key in keys.sorted() where key.hasPrefix(SavedModifierMapping.prefix) {
                guard let value = CFPreferencesCopyValue(key as CFString, domain, kCFPreferencesCurrentUser, host) else {
                    throw KLFailure("A saved modifier mapping changed during the scan. Scan again.")
                }
                let forced = CFPreferencesAppValueIsForced(key as CFString, domain)
                mappings.append(try SavedModifierMapping(scope: scope, key: key, value: value, forced: forced))
            }
        }
        return mappings
    }

    func clearSavedModifierMappings(expected: [SavedModifierMapping]) throws {
        guard !expected.isEmpty else { return }
        try checkConsole()
        let current = try savedModifierMappings()
        guard current == expected else { throw KLFailure("Saved modifier mappings changed. Scan again before resetting.") }
        guard !current.contains(where: \.forced) else { throw KLFailure("Some modifier mappings are managed by macOS or your administrator.") }
        let domain = kCFPreferencesAnyApplication
        for setting in current {
            CFPreferencesSetValue(setting.key as CFString, nil, domain, kCFPreferencesCurrentUser, cfHost(setting.scope))
        }
        for scope in Set(current.map(\.scope)) {
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, cfHost(scope)) else {
                throw KLFailure("macOS could not save the modifier-key reset.")
            }
        }
        guard try savedModifierMappings().isEmpty else { throw KLFailure("Saved modifier mappings remain after the reset.") }
    }

    func keyboardEventHandlers() -> [String]? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return nil }
        guard count > 0 else { return [] }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return nil }
        let keyboardEvents = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        var names: Set<String> = []
        for tap in taps.prefix(Int(count)) {
            guard tap.enabled, tap.options == .defaultTap,
                  tap.eventsOfInterest & keyboardEvents != 0,
                  tap.tappingProcess > 0, tap.tappingProcess != getpid() else { continue }
            let app = NSRunningApplication(processIdentifier: tap.tappingProcess)
            guard app?.bundleIdentifier?.hasPrefix("com.apple.") != true else { continue }
            names.insert(app?.localizedName ?? app?.bundleIdentifier ?? "Process \(tap.tappingProcess)")
        }
        return names.sorted()
    }

    func bootID() throws -> String {
        var error: NSError?
        guard let value = KLBootID(&error) else { throw error ?? KLFailure("Cannot identify the current boot.") as NSError }
        return value
    }
    func keyboards() throws -> [Keyboard] {
        var error: NSError?
        guard let items = KLKeyboardServices(&error) else { throw error ?? KLFailure("Cannot access keyboard services.") as NSError }
        return try items.map { item in
            guard let id = item["id"] as? String, let values = item["mapping"] as? [String: NSNumber], UInt64(id) != nil else { throw KLFailure("Invalid keyboard service data.") }
            let map = values.mapValues { $0.uint64Value }
            let builtIn = (item["builtIn"] as? NSNumber)?.boolValue
            return Keyboard(id: id, name: item["name"] as? String ?? "Keyboard", map: map, builtIn: builtIn, modelID: item["modelID"] as? String)
        }.sorted { $0.id < $1.id }
    }
    func writeKeyboard(id: String, expected: KeyMap, desired: KeyMap) throws {
        var error: NSError?
        var attempted = ObjCBool(false)
        guard KLWriteKeyboard(id, expected.mapValues { NSNumber(value: $0) }, desired.mapValues { NSNumber(value: $0) }, &attempted, &error) else {
            let failure = error ?? KLFailure("Keyboard mapping could not be verified.") as NSError
            if !attempted.boolValue { throw KeyboardWriteNotAttempted(reason: failure.localizedDescription) }
            throw failure
        }
    }

    private func checkPref(_ key: PrefKey) throws {
        guard key.domain.keys.contains(key.key) else { throw KLFailure("Unrelated preference was not allowed.") }
    }
    func preference(_ key: PrefKey) throws -> PrefValue? {
        try checkPref(key)
        let domain = cfDomain(key.domain), host = cfHost(key.scope)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, host) else { throw KLFailure("Cannot read \(key.domain.rawValue) preferences.") }
        if let value = CFPreferencesCopyValue(key.key as CFString, domain, kCFPreferencesCurrentUser, host) {
            let result = try PrefValue(value)
            guard result.valid(for: key.domain) else { throw KLFailure("Unrecognized type for \(key.key).") }
            return result
        }
        return nil
    }
    func writePreferences(_ updates: [PrefUpdate]) throws {
        if updates.isEmpty { return }
        try checkConsole()
        // Validate and compare all readbacks before any write in a group.
        for update in updates {
            try checkPref(update.key)
            guard update.value?.valid(for: update.key.domain) ?? true else { throw KLFailure("Invalid preference value.") }
            let domain = cfDomain(update.key.domain)
            guard !CFPreferencesAppValueIsForced(update.key.key as CFString, domain) else { throw KLFailure("\(update.key.key) is managed by macOS or your administrator.") }
            guard try preference(update.key) == update.expected else { throw KLFailure("\(update.key.key) changed independently; no overwrite was attempted.") }
        }
        for update in updates {
            CFPreferencesSetValue(update.key.key as CFString, update.value?.object, cfDomain(update.key.domain), kCFPreferencesCurrentUser, cfHost(update.key.scope))
        }
        for domain in Set(updates.map { $0.key.domain }) {
            for scope in Set(updates.filter { $0.key.domain == domain }.map { $0.key.scope }) {
                guard CFPreferencesSynchronize(cfDomain(domain), kCFPreferencesCurrentUser, cfHost(scope)) else { throw KLFailure("Preference write failed for \(domain.rawValue).") }
            }
        }
        for update in updates {
            guard try preference(update.key) == update.value else { throw KLFailure("Preference readback did not match for \(update.key.key).") }
        }
    }

    func refresh(_ domain: Domain) throws {
        let service: String
        switch domain { case .dock: service = "Dock"; case .airDrop: service = "sharingd"; case .global: return }
        try checkConsole()
        let args = ["-x", "-u", String(getuid()), service]
        let previous = try command("/usr/bin/pgrep", args)
        guard [0, 1].contains(previous.status) else { throw KLFailure("Cannot inspect \(service) in the current user session.") }
        let old = Set(previous.stdout.split(whereSeparator: \.isWhitespace))
        if old.isEmpty { return } // the next service launch will read the preference
        let result = try command("/usr/bin/killall", ["-u", String(getuid()), service])
        guard result.status == 0 else { throw KLFailure("Could not refresh \(service) normally.") }
        let deadline = ProcessInfo.processInfo.systemUptime + (domain == .dock ? 8 : 15)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let check = try command("/usr/bin/pgrep", args)
            let current = Set(check.stdout.split(whereSeparator: \.isWhitespace))
            if check.status == 0, !current.isEmpty, current.isDisjoint(with: old) { return }
            if check.status != 0 && check.status != 1 { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        // sharingd is on-demand on some systems. If all original processes
        // are gone, no stale instance remains; do not force it to launch.
        let check = try command("/usr/bin/pgrep", args)
        if domain == .airDrop && check.status == 1 { return }
        throw KLFailure("\(service) refresh could not be verified.")
    }
    func linear() throws -> Int? {
        var error: NSError?
        let value = KLLinearMouse(&error)
        if let error = error { throw error }
        return value?.intValue
    }
    func setLinear(_ value: Int) throws {
        var error: NSError?
        guard KLSetLinearMouse(value, &error) else { throw error ?? KLFailure("Mouse acceleration could not be verified.") as NSError }
    }

    private func magnets() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: magnetID).filter { !$0.isTerminated }
    }
    func magnet() throws -> String? {
        let running = magnets()
        let paths = Set(running.compactMap { $0.bundleURL?.path })
        guard running.isEmpty || paths.count == 1 else { throw KLFailure("The original running Magnet app cannot be identified safely.") }
        return paths.first
    }
    func quitMagnet() throws {
        for app in magnets() where !app.terminate() && !app.isTerminated { throw KLFailure("Magnet refused a normal quit. It was not force-killed.") }
        let end = ProcessInfo.processInfo.systemUptime + 8
        while !magnets().isEmpty && ProcessInfo.processInfo.systemUptime < end { Thread.sleep(forTimeInterval: 0.1) }
        guard magnets().isEmpty else { throw KLFailure("Magnet did not quit. It was not force-killed.") }
    }
    func launchMagnet(_ path: String) throws {
        guard magnets().isEmpty else { return }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard Bundle(url: url)?.bundleIdentifier == magnetID else { throw KLFailure("The earlier Magnet application is no longer at its verified path.") }
        let config = NSWorkspace.OpenConfiguration(); config.activates = false
        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success, !magnets().isEmpty else { throw KLFailure("Magnet restart could not be verified.") }
    }

    func awdl() throws -> Bool? { KLAWDLSwitch()?.boolValue }
    func setAWDL(_ up: Bool, authorized: Bool) throws {
        try checkConsole()
        guard authorized else { throw KLFailure("Open the app to authorize restoring the optional AWDL setting.") }
        if try awdl() == up { return }
        // The script text is fixed, not interpolated from a user-controlled
        // path or string. Apple's standard administrator dialogue is used;
        // there is no sudoers entry, privileged helper, or password storage.
        let script = up ? "do shell script \"/sbin/ifconfig awdl0 up\" with administrator privileges" : "do shell script \"/sbin/ifconfig awdl0 down\" with administrator privileges"
        let result = try command("/usr/bin/osascript", ["-e", script], timeout: 120)
        guard result.status == 0 else { throw KLFailure("AWDL was not authorized or the system declined the change. \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
        guard try awdl() == up else { throw KLFailure("AWDL interface state did not match; the journal is retained.") }
    }

    private func audioLockHeld() -> Bool {
        let path = paths.audioStatus.path + ".lock"
        let fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 { return false }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid() else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { return errno == EWOULDBLOCK }
        flock(fd, LOCK_UN); return false
    }
    func audioStatus() -> AudioStatus? {
        guard let (bytes, _) = try? Disk.read(paths.audioStatus, maximum: 64 * 1024),
              var status = try? JSONDecoder().decode(AudioStatus.self, from: bytes) else { return nil }
        if !audioLockHeld() { status.running = false }
        return status
    }
    func startAudio(_ token: String) throws {
        if let status = audioStatus(), status.token == token, status.running { return }
        let endOld = ProcessInfo.processInfo.systemUptime + 6
        while audioLockHeld() && ProcessInfo.processInfo.systemUptime < endOld { Thread.sleep(forTimeInterval: 0.15) }
        guard !audioLockHeld() else { throw KLFailure("A prior audio helper has not released its output.") }
        guard FileManager.default.isExecutableFile(atPath: audioExecutable.path) else { throw KLFailure("The optional audio helper is missing.") }
        let process = Process(); process.executableURL = audioExecutable
        process.arguments = ["guard", paths.state.path, token, paths.audioStatus.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        try process.run()
        let end = ProcessInfo.processInfo.systemUptime + 5
        while ProcessInfo.processInfo.systemUptime < end {
            if let status = audioStatus(), status.token == token, status.running { return }
            if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw KLFailure("Optional AirPods output helper did not confirm readiness.")
    }
    func stopAudio(_ token: String) throws {
        // Journal phase is already restoring; the guard exits by itself. No
        // arbitrary PID is signalled, even if a stale status file exists.
        let end = ProcessInfo.processInfo.systemUptime + 6
        while audioLockHeld() && ProcessInfo.processInfo.systemUptime < end { Thread.sleep(forTimeInterval: 0.1) }
        guard !audioLockHeld() else { throw KLFailure("AirPods output helper has not released; try Restore again.") }
    }
}
