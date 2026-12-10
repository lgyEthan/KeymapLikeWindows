import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

// Native, idle event-driven helper. No polling timer runs while idle; device
// arrivals and the registered hotkey are event-driven. Optional Slack
// compatibility installs a separate per-process tap only when needed.
// Never accepts a command from distributed notifications: they only trigger a
// read of the authenticated local journal to update the shortcut registration.
private final class Agent {
    let paths = Paths.user()
    lazy var controller = Controller(paths: paths, backend: SystemBackend(paths: paths))
    let queue = DispatchQueue(label: "keymaplikewindows.agent.worker", qos: .utility)
    var report = AgentReport()
    lazy var slackKeys = SlackHomeEnd { [weak self] status in
        self?.report.slackHomeEnd = status
        self?.publish()
    }
    var deviceWatcher: NSObject?
    var observers: [NSObjectProtocol] = []
    private lazy var shortcut = AgentShortcut(pressed: { [weak self] in self?.hotkeyPressed() },
                                              changed: { [weak self] in self?.publishShortcut() })
    private var shortcutMessage: String?
    private var shortcutRevision: UInt64?
    private var queuedShortcutRevision: UInt64?
    var busy = false, pendingPress = false, pendingSync = false
    var pendingOrigin: Origin?
    var debounce: DispatchWorkItem?
    var pressedAt = 0.0, lastFire = 0.0

    private func installWatcherIfNeeded() {
        guard deviceWatcher == nil else { return }
        deviceWatcher = KLWatchHIDDevices { [weak self] in self?.scheduleDevice() }
        report.watcher = deviceWatcher != nil
    }
    func begin(startedAtLogin: Bool) {
        report.startedAtLogin = startedAtLogin
        installWatcherIfNeeded()
        observers.append(DistributedNotificationCenter.default().addObserver(forName: stateChanged, object: nil, queue: .main) { [weak self] _ in self?.syncHotkey() })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleDevice() })
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.run(.sessionActivation) })
        run(startedAtLogin ? .login : .device)
    }
    func publish() {
        report.updated = Date().timeIntervalSince1970
        if let bytes = try? Store.canonical(report) { try? Disk.atomic(bytes, to: paths.agentStatus) }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name(stateChanged.rawValue + ".agent"), object: nil, userInfo: nil, deliverImmediately: true)
    }
    func scheduleDevice() {
        debounce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.run(.device) }
        debounce = item; DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }
    func run(_ origin: Origin, expectedRevision: UInt64? = nil) {
        if busy {
            if let expectedRevision { queuedShortcutRevision = expectedRevision }
            else if origin == .sessionActivation || pendingOrigin == nil { pendingOrigin = origin }
            return
        }
        busy = true; report.message = "Checking mode…"; publish()
        let c = controller
        queue.async { [weak self] in
            var failure: String?
            do {
                if origin == .shortcut { _ = try c.toggleFromShortcut(expectedRevision: expectedRevision) }
                else { _ = try c.resume(origin: origin) }
            } catch { failure = error.localizedDescription }
            let state = try? c.state()
            let keyboard = try? c.backend.keyboards()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false; self.report.lastError = failure
                self.configure(state, keyboards: keyboard)
                self.continuePending()
            }
        }
    }
    func syncHotkey() {
        if busy { pendingSync = true; return }
        installWatcherIfNeeded()
        busy = true
        let c = controller
        queue.async { [weak self] in
            let state = try? c.state(), keyboard = try? c.backend.keyboards()
            DispatchQueue.main.async {
                guard let self = self else { return }; self.busy = false
                if state?.phase == .stable && state?.error == nil { self.report.lastError = nil }
                self.configure(state, keyboards: keyboard)
                self.continuePending()
            }
        }
    }
    func continuePending() {
        if let revision = queuedShortcutRevision {
            queuedShortcutRevision = nil
            if shortcutRevision == revision { run(.shortcut, expectedRevision: revision); return }
        }
        if let next = pendingOrigin { pendingOrigin = nil; pendingSync = false; run(next) }
        else if pendingSync { pendingSync = false; syncHotkey() }
    }
    func unregister() {
        shortcutRevision = nil
        shortcutMessage = nil
        shortcut.configure(nil)
        report.registered = false
    }
    private func publishShortcut() {
        guard let shortcutMessage else { return }
        report.registered = shortcut.status == .registered
        switch shortcut.status {
        case .starting: report.message = "Starting shortcut…"
        case .registered: report.message = shortcutMessage
        case .unavailable: report.message = "Shortcut unavailable or in use · use app"
        }
        publish()
    }
    func configure(_ state: Journal?, keyboards: [Keyboard]?) {
        slackKeys.setEnabled(state?.wantsLiveHomeEnd == true)
        guard let state = state else { unregister(); report.message = "Mode record unavailable · open app"; publish(); return }
        if !state.needsKeyboardAgent {
            unregister()
            report.message = "Off"
            publish()
            CFRunLoopStop(CFRunLoopGetMain())
            return
        }
        guard state.phase == .stable else { unregister(); report.message = "Restoration required · open app"; publish(); return }
        let reconnect = state.wantsKeyboardReconnect
            ? (report.watcher ? "Keyboard reconnect active" : "Keyboard reconnect watcher unavailable") : nil
        guard state.options.shortcut else {
            unregister()
            if let reconnect {
                report.message = reconnect
            } else if state.options.automatic {
                report.message = "Login helper active"
            } else {
                report.message = "Live Home / End helper enabled"
            }
            publish(); return
        }
        guard let keyboards, !keyboards.isEmpty else {
            unregister(); report.message = "Shortcut unavailable · keyboard readback unavailable"; publish(); return
        }
        let preset = state.mode.isPreset ? state.activeOptions.preset(for: state.mode) : nil
        guard let chord = GameShortcutChord.detect(in: keyboards, preset: preset) else {
            unregister(); report.message = "Shortcut ambiguous with existing key mappings · use app"; publish(); return
        }
        let wanted: UInt32
        let combo: String
        switch chord {
        case .controlOption: wanted = UInt32(controlKey | optionKey); combo = "⌃⌥G"
        case .commandOption: wanted = UInt32(cmdKey | optionKey); combo = "⌘⌥G"
        case .commandControl: wanted = UInt32(cmdKey | controlKey); combo = "⌘⌃G"
        }
        shortcutRevision = state.revision
        shortcutMessage = ["Game shortcut active (macOS \(combo))", reconnect].compactMap { $0 }.joined(separator: " · ")
        shortcut.configure(wanted)
        publishShortcut()
    }
    func hotkeyPressed() {
        let now = ProcessInfo.processInfo.systemUptime
        guard let revision = shortcutRevision, !pendingPress, queuedShortcutRevision == nil, now - lastFire > 0.8 else { return }
        pendingPress = true; pressedAt = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.awaitRelease(revision: revision) }
    }
    func awaitRelease(revision: UInt64) {
        guard pendingPress else { return }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        if flags.intersection(modifiers).isEmpty {
            pendingPress = false; lastFire = ProcessInfo.processInfo.systemUptime
            if shortcutRevision == revision { run(.shortcut, expectedRevision: revision) }
        } else if ProcessInfo.processInfo.systemUptime - pressedAt < 8 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.awaitRelease(revision: revision) }
        } else { pendingPress = false; report.lastError = "Release the modifier keys and try again."; publish() }
    }
}

final class AgentShortcut {
    enum Status { case starting, registered, unavailable }

    private(set) var status = Status.unavailable
    private var desired: UInt32?
    private var running: UInt32?
    private var process: Process?
    private var stopping = false
    private let executableURL: URL
    private let pressed: () -> Void
    private let changed: () -> Void

    init(executableURL: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/KeymapShortcut"),
         pressed: @escaping () -> Void, changed: @escaping () -> Void) {
        self.executableURL = executableURL
        self.pressed = pressed
        self.changed = changed
    }

    func configure(_ flags: UInt32?) {
        desired = flags
        if let process {
            if running != flags && !stopping {
                stopping = true
                status = .starting
                if process.isRunning { process.terminate() }
            }
            return
        }
        guard let flags else { return }
        let child = Process()
        child.executableURL = executableURL
        child.arguments = [String(flags)]
        child.standardInput = Pipe()
        child.standardError = FileHandle.nullDevice
        let output = Pipe()
        child.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self, weak child] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                guard let self, let child, self.process === child, !self.stopping else { return }
                for byte in data {
                    switch byte {
                    case 82: self.status = .registered; self.changed()
                    case 80: if self.status == .registered { self.pressed() }
                    default: break
                    }
                }
            }
        }
        child.terminationHandler = { [weak self] child in
            DispatchQueue.main.async {
                guard let self, self.process === child else { return }
                self.process = nil
                self.running = nil
                let reconfigure = self.stopping
                self.stopping = false
                self.status = .unavailable
                if reconfigure { self.configure(self.desired) }
                self.changed()
            }
        }
        do {
            try child.run()
            process = child
            running = flags
            status = .starting
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            status = .unavailable
        }
    }
}

enum AgentMain {
    static func run(startedAtLogin: Bool) {
        let paths = Paths.user()
        guard (try? Disk.directory(paths.root, create: false)) != nil else { return }
        let fd = open(paths.agentLock.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1 else { return }
        let store = Store(paths)
        guard claimLock(fd, store: store, startedAtLogin: startedAtLogin) else { return }
        // A launch already queued by macOS can arrive after the app turns
        // login startup off or prepares for removal.
        if startedAtLogin, (try? store.withLock { try store.load().options.automatic }) != true {
            return
        }
        // An NSApplication in this worker registers the main bundle with
        // Launch Services, which can send reopen requests to the worker.
        // Drive its event sources without registering a second application.
        let agent = Agent(); agent.begin(startedAtLogin: startedAtLogin)
        withExtendedLifetime(agent) { CFRunLoopRun() }
    }

    private enum Handoff { case retry, waitForExit, decline }

    static func claimLock(_ fd: Int32, store: Store, startedAtLogin: Bool) -> Bool {
        var deadline = ProcessInfo.processInfo.systemUptime + 2
        var waitingForExit = false
        repeat {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
            guard errno == EWOULDBLOCK || errno == EINTR else { return false }
            // A worker may hold the lock before publishing its first report.
            if !waitingForExit, let owner = AgentReport.running(in: store.paths) {
                guard owner.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: appBundleBuild,
                                             startedAtLogin: startedAtLogin) else { return false }
                let handoff = try? store.withLock { () -> Handoff in
                    guard AgentReport.running(in: store.paths)?.pid == owner.pid else { return .retry }
                    if startedAtLogin, try !store.load().options.automatic { return .decline }
                    // The journal lock keeps the outgoing worker from being
                    // terminated while it is changing system settings.
                    return kill(owner.pid, SIGTERM) == 0 ? .waitForExit : .retry
                }
                switch handoff {
                case .retry: break
                case .waitForExit:
                    waitingForExit = true
                    deadline = ProcessInfo.processInfo.systemUptime + 2
                case .decline, nil: return false
                }
            }
            usleep(30_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return flock(fd, LOCK_EX | LOCK_NB) == 0
    }
}
