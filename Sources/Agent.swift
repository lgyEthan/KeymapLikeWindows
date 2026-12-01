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
    var busy = false, pendingPress = false, pendingSync = false
    var pendingOrigin: Origin?
    var debounce: DispatchWorkItem?
    var pressedAt = 0.0, lastFire = 0.0

    func begin(startedAtLogin: Bool) {
        report.startedAtLogin = startedAtLogin
        deviceWatcher = KLWatchHIDDevices { [weak self] in self?.scheduleDevice() }
        report.watcher = deviceWatcher != nil
        observers.append(DistributedNotificationCenter.default().addObserver(forName: stateChanged, object: nil, queue: .main) { [weak self] _ in self?.syncHotkey() })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleDevice() })
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.run(.login) })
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
    func run(_ origin: Origin) {
        if busy {
            if origin == .login || pendingOrigin == nil { pendingOrigin = origin }
            return
        }
        busy = true; report.message = "Checking mode…"; publish()
        let c = controller
        queue.async { [weak self] in
            var failure: String?
            do {
                if origin == .shortcut { _ = try c.toggleFromShortcut() }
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
        if let next = pendingOrigin { pendingOrigin = nil; pendingSync = false; run(next) }
        else if pendingSync { pendingSync = false; syncHotkey() }
    }
    func unregister() {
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
        let layout: KeyboardShortcutLayout?
        if let keyboards = keyboards, !keyboards.isEmpty {
            let order = state.mode.isPreset ? state.activeOptions.preset(for: state.mode).order : nil
            layout = KeyboardShortcutLayout.detect(in: keyboards, externalOrder: order ?? state.activeOptions.keyboardOrder)
        } else {
            // An active Windows profile might still be using the earlier cycle.
            layout = state.mode.isPreset ? nil : .original
        }
        guard let layout else {
            unregister(); report.message = "Shortcut ambiguous with existing key mappings · use app"; publish(); return
        }
        let wanted: UInt32
        switch layout {
        case .original: wanted = UInt32(controlKey | optionKey)
        case .windows: wanted = UInt32(cmdKey | optionKey)
        case .legacyWindows: wanted = UInt32(cmdKey | controlKey)
        }
        let readback = keyboards?.isEmpty != false ? " (key readback unavailable)" : ""
        shortcutMessage = ["Ctrl + Option + G active" + readback, reconnect].compactMap { $0 }.joined(separator: " · ")
        shortcut.configure(wanted)
        publishShortcut()
    }
    func hotkeyPressed() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !busy, !pendingPress, now - lastFire > 0.8 else { return }
        pendingPress = true; pressedAt = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.awaitRelease() }
    }
    func awaitRelease() {
        guard pendingPress else { return }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        if flags.intersection(modifiers).isEmpty {
            pendingPress = false; lastFire = ProcessInfo.processInfo.systemUptime
            if !busy { run(.shortcut) }
        } else if ProcessInfo.processInfo.systemUptime - pressedAt < 8 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.awaitRelease() }
        } else { pendingPress = false; report.lastError = "Release the modifier keys and try again."; publish() }
    }
}

private final class AgentShortcut {
    enum Status { case starting, registered, unavailable }

    private(set) var status = Status.unavailable
    private var desired: UInt32?
    private var running: UInt32?
    private var process: Process?
    private var stopping = false
    private let pressed: () -> Void
    private let changed: () -> Void

    init(pressed: @escaping () -> Void, changed: @escaping () -> Void) {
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
        child.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/KeymapShortcut")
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
                self.stopping = false
                self.status = .unavailable
                if self.desired != flags { self.configure(self.desired) }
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
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            // A worker with an older journal decoder must release the lock
            // before it can reload and rewrite records from this version.
            let stopped = try? Store(paths).withLock {
                guard let previous = AgentReport.running(at: paths.agentStatus),
                      previous.protocolVersion < agentProtocolVersion,
                      KLProcessHasKeyboardAgentLock(previous.pid, paths.agentLock.path) else { return false }
                return kill(previous.pid, SIGTERM) == 0
            }
            guard stopped == true else { return }
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return }
                usleep(30_000)
            }
        }
        // An NSApplication in this worker registers the main bundle with
        // Launch Services, which can send reopen requests to the worker.
        // Drive its event sources without registering a second application.
        let agent = Agent(); agent.begin(startedAtLogin: startedAtLogin)
        withExtendedLifetime(agent) { CFRunLoopRun() }
    }
}
