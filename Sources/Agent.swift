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
    var registration: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    var registeredFlags: UInt32?
    var busy = false, pendingPress = false, pendingSync = false
    var pendingOrigin: Origin?
    var debounce: DispatchWorkItem?
    var pressedAt = 0.0, lastFire = 0.0

    func begin(startedAtLogin: Bool) {
        report.startedAtLogin = startedAtLogin
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let rc = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            if let context = context { Unmanaged<Agent>.fromOpaque(context).takeUnretainedValue().hotkeyPressed() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        if rc != noErr { report.lastError = "Global shortcut handler unavailable (\(rc)). Use the app." }
        deviceWatcher = KLWatchHIDDevices { [weak self] in self?.scheduleDevice() }
        report.watcher = deviceWatcher != nil
        observers.append(DistributedNotificationCenter.default().addObserver(forName: stateChanged, object: nil, queue: .main) { [weak self] _ in self?.syncHotkey() })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleDevice() })
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.run(.login) })
        if startedAtLogin { run(.login) }
        else { syncHotkey() }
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
        if let registration = registration { UnregisterEventHotKey(registration) }
        registration = nil; registeredFlags = nil; report.registered = false
    }
    func configure(_ state: Journal?, keyboards: [Keyboard]?) {
        slackKeys.setEnabled(state?.wantsLiveHomeEnd == true)
        guard let state = state else { unregister(); report.message = "Mode record unavailable · open app"; publish(); return }
        if !state.needsKeyboardAgent {
            unregister()
            report.message = "Off"
            publish()
            NSApplication.shared.terminate(nil)
            return
        }
        guard state.phase == .stable else { unregister(); report.message = "Restoration required · open app"; publish(); return }
        guard state.options.shortcut else {
            unregister()
            if state.options.automatic {
                report.message = report.watcher ? "Login & reconnect helper active" : "Login helper active · reconnect watcher unavailable"
            } else {
                report.message = state.options.slackHomeEnd == true ? "Live Home / End helper enabled" : "Helper disabled"
            }
            publish(); return
        }
        guard eventHandler != nil else { unregister(); report.message = "Shortcut unavailable · use app"; publish(); return }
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
        if registeredFlags != wanted || registration == nil {
            unregister()
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: 0x4B4C5732, id: 1)
            let rc = RegisterEventHotKey(UInt32(kVK_ANSI_G), wanted, key, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
            if rc == noErr, let ref = ref { registration = ref; registeredFlags = wanted; report.registered = true }
            else { report.message = "Shortcut conflict (\(rc)) · use app"; publish(); return }
        }
        report.message = "Ctrl + Option + G active" + (state.options.automatic ? (report.watcher ? " · auto reapply" : " · login only") : "")
        if keyboards?.isEmpty != false { report.message += " (key readback unavailable)" }
        publish()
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
        // The same signed app owns the permission and the session worker.
        // The lock also covers instances launched by Service Management.
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let agent = Agent(); agent.begin(startedAtLogin: startedAtLogin)
        withExtendedLifetime(agent) { application.run() }
    }
}
