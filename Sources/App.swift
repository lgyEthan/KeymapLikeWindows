import SwiftUI
import AppKit
import ApplicationServices
import ServiceManagement
import UniformTypeIdentifiers
import Darwin

private let testKeysBundle = "KeymapInputTest.app"
private let testKeysBundleIdentifier = "com.giyeoklee.keymaplikewindows.test-keys"
private let loginAgentBuildKey = "RegisteredKeyboardLoginAgentBuild"

struct AppNotice {
    enum Kind { case information, warning, success }
    let kind: Kind
    let text: String
}

@MainActor final class AppModel: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var working = false
    @Published var applyingMode: Mode?
    @Published var verifiedModeChange: UUID?
    @Published var notice: AppNotice?
    @Published var agentMessage = "Off"
    @Published var approvalNeeded = false
    @Published private(set) var loginStartupNeedsRepair = false
    @Published var agentNeedsAttention = false
    @Published var liveHomeEndStatus: LiveHomeEndStatus?
    @Published var keyboardResetReview: KeyboardResetReview?
    @Published var keyboardResetNotice: AppNotice?
    @Published var keyboardResetBackup: URL?
    @Published private(set) var terminalShell = TerminalShell.loginShell ?? .zsh
    @Published private(set) var terminalHomeEndStatus: TerminalHomeEnd.Status?
    @Published private(set) var terminalHomeEndNotice: AppNotice?
    let paths = Paths.user()
    private let queue = DispatchQueue(label: "keymaplikewindows.ui.worker", qos: .userInitiated)
    private lazy var controller = Controller(paths: paths, backend: SystemBackend(paths: paths))
    private var observer: NSObjectProtocol?
    private var agentObserver: NSObjectProtocol?
    private var deviceWatcher: NSObject?
    private var deviceRefresh: DispatchWorkItem?
    private var refreshPending = false
    private var sessionAgent: Process?
    private var retiringLoginAgent: DispatchSourceProcess?
    private var repairingLoginAgent = false
    private var attemptedLoginStartupRepair = false
    private var attemptedSessionAgent = false
    private var keyTester: NSRunningApplication?
    @Published private(set) var openingKeyTester = false

    init(previewOnly: Bool = false) {
        if previewOnly { return }
        deviceWatcher = KLWatchHIDDevices { [weak self] in
            guard let self, self.snapshot?.journal.needsKeyboardAgent != true else { return }
            // Original and inactive slots can have no helper to announce a
            // new keyboard to the model picker.
            self.deviceRefresh?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.refresh(preservingNotice: true) }
            self.deviceRefresh = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
        }
        observer = DistributedNotificationCenter.default().addObserver(forName: stateChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh(preservingNotice: true) }
        }
        agentObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(stateChanged.rawValue + ".agent"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAgent() }
        }
    }
    deinit {
        retiringLoginAgent?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        if let agentObserver { DistributedNotificationCenter.default().removeObserver(agentObserver) }
    }

    private func execute<Value>(_ operation: @escaping (Controller) throws -> Value, clearNotice: Bool = true,
                                afterward: ((Result<Value, Error>) -> Void)? = nil) {
        guard !working else { return }
        working = true
        if clearNotice { notice = nil }
        let c = controller
        queue.async { [weak self] in
            var outcome = Result { try operation(c) }
            let result: Snapshot?
            do { result = try c.inspect(create: true) }
            catch {
                result = nil
                if case .success = outcome { outcome = .failure(error) }
            }
            let completed = outcome
            DispatchQueue.main.async {
                guard let self else { return }
                self.snapshot = result
                if case .failure(let error) = completed {
                    self.notice = AppNotice(kind: .warning, text: error.localizedDescription)
                }
                self.working = false
                afterward?(completed)
                self.refreshAgent()
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh(preservingNotice: true)
                }
            }
        }
    }

    func refresh(preservingNotice: Bool = false) {
        if working { refreshPending = true; return }
        execute({ try $0.migrateSavedSettings() }, clearNotice: !preservingNotice)
    }

    private var windowsHomeEndActive: Bool {
        guard let state = snapshot?.journal else { return false }
        return state.mode.isPreset && state.activeOptions.preset(for: state.mode).homeEnd
    }

    private func showHomeEndReminder() {
        notice = AppNotice(kind: .information, text: "Reopen AppKit editors to load the bindings. Enable Live Home / End to detect editable text across apps.")
    }

    func choose(_ mode: Mode) {
        applyProfile(mode) { try $0.select(mode) }
    }

    func assignLayout(_ layout: PresetLayout, to slot: Mode, onSuccess: @escaping () -> Void) {
        applyProfile(layout == .unassigned ? nil : slot, onSuccess: onSuccess) {
            try $0.assignLayout(layout, to: slot)
        }
    }

    private func applyProfile(_ mode: Mode?, onSuccess: (() -> Void)? = nil,
                              _ operation: @escaping (Controller) throws -> Journal) {
        guard !working else { return }
        let previouslyActive = windowsHomeEndActive
        applyingMode = mode
        verifiedModeChange = nil
        execute({
            let applied = try operation($0).mode
            try $0.migrateSavedSettings()
            return applied
        }) { [weak self] result in
            guard let self else { return }
            self.applyingMode = nil
            guard case .success(let mode) = result, let snapshot = self.snapshot else { return }
            onSuccess?()
            guard snapshot.journal.mode == mode, snapshot.journal.phase == .stable else { return }
            let verified = mode.isPreset ? snapshot.keyboardReadback?.allMatch == true
                : !snapshot.features.contains { $0.level == .attention }
            if verified { self.verifiedModeChange = UUID() }
            if snapshot.journal.options.liveHomeEnd != true && (previouslyActive || self.windowsHomeEndActive) {
                self.showHomeEndReminder()
            }
        }
    }

    func openTestKeys() {
        guard !working && !openingKeyTester else { return }
        openingKeyTester = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.addsToRecentItems = false
        let tester = Bundle.main.bundleURL.appending(path: "Contents/Helpers", directoryHint: .isDirectory)
            .appending(path: testKeysBundle, directoryHint: .isDirectory)
        NSWorkspace.shared.openApplication(at: tester, configuration: configuration) { [weak self] app, error in
            Task { @MainActor in
                guard let self else { return }
                self.openingKeyTester = false
                guard let app, error == nil, app.bundleIdentifier == testKeysBundleIdentifier else {
                    self.notice = AppNotice(kind: .warning, text: error?.localizedDescription ?? "Could not open a fresh Test Keys window.")
                    return
                }
                if let previous = self.keyTester, previous.processIdentifier != app.processIdentifier {
                    _ = previous.terminate()
                }
                self.keyTester = app
            }
        }
    }

    func changeHomeEnd(_ enabled: Bool) {
        guard let displayedMode = snapshot?.journal.mode else { return }
        execute({
            _ = try $0.setHomeEnd(enabled, expectedMode: displayedMode)
            if enabled { try $0.migrateSavedSettings() }
        }) { [weak self] result in
            guard let self, case .success = result, let state = self.snapshot?.journal,
                  state.mode.isPreset, state.options.liveHomeEnd != true else { return }
            self.showHomeEndReminder()
        }
    }

    func changeGameOption(airPods: Bool? = nil, awdl: Bool? = nil) {
        execute({ _ = try $0.setGameOption(airPods: airPods, awdl: awdl) })
    }

    func enableLiveHomeEnd() {
        guard let baseline = snapshot?.journal.options else { return }
        var options = baseline
        options.liveHomeEnd = true
        save(options, editedFrom: baseline)
    }

    func retrySessionAgent() {
        attemptedSessionAgent = false
        if AgentReport.current(in: paths) != nil {
            execute({ try $0.resume(origin: .device) })
        } else {
            refreshAgent()
        }
    }

    func repairLoginStartup() {
        guard snapshot?.journal.options.automatic == true, !repairingLoginAgent else { return }
        let service = SMAppService.agent(plistName: agentPlistName)
        guard service.status != .requiresApproval else { return }
        attemptedLoginStartupRepair = true
        repairingLoginAgent = true
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.repairingLoginAgent = false
                self.refreshAgent()
            }
            do {
                if service.status == .enabled {
                    self.watchRetiringLoginAgent()
                    try await service.unregister()
                }
                // The user may have turned off login startup while macOS
                // was unregistering the old executable.
                guard self.snapshot?.journal.options.automatic == true else {
                    UserDefaults.standard.removeObject(forKey: loginAgentBuildKey)
                    return
                }
                try self.registerLoginAgent(service)
            } catch {
                self.notice = AppNotice(kind: .warning, text: "Could not register the keyboard helper. \(error.localizedDescription)")
            }
        }
    }

    private func registerLoginAgent(_ service: SMAppService) throws {
        do {
            try service.register()
        } catch {
            // macOS can register the item while withholding permission to run.
            guard service.status == .requiresApproval else { throw error }
        }
        if let appBundleBuild { UserDefaults.standard.set(appBundleBuild, forKey: loginAgentBuildKey) }
    }

    private func watchRetiringLoginAgent() {
        guard snapshot?.journal.needsKeyboardAgent == true, let worker = AgentReport.running(in: paths),
              worker.startedAtLogin else { return }
        retiringLoginAgent?.cancel()
        let pid = worker.pid
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.retiringLoginAgent?.handle == UInt(pid) else { return }
                self.retiringLoginAgent?.cancel()
                self.retiringLoginAgent = nil
                self.attemptedSessionAgent = false
                self.refreshAgent()
            }
        }
        retiringLoginAgent = exit
        exit.resume()
    }

    private func manageAgent(_ enabled: Bool) throws {
        // The in-flight repair reads the latest saved option before registering.
        guard !repairingLoginAgent else { return }
        let service = SMAppService.agent(plistName: agentPlistName)
        if enabled {
            if service.status == .notRegistered || service.status == .notFound {
                attemptedLoginStartupRepair = true
                try registerLoginAgent(service)
            }
        } else {
            if service.status == .enabled || service.status == .requiresApproval {
                watchRetiringLoginAgent()
                try service.unregister()
            }
            UserDefaults.standard.removeObject(forKey: loginAgentBuildKey)
            attemptedLoginStartupRepair = false
        }
    }

    func save(_ options: Options, editedFrom baseline: Options, completion: ((Options, Bool) -> Void)? = nil) {
        execute({ _ = try $0.updateOptions(options, editedFrom: baseline, applyGame: true) }) { [weak self] result in
            guard let self, let saved = self.snapshot?.journal.options else { return }
            do {
                try self.manageAgent(saved.automatic)
            }
            catch {
                var message = "Could not update the login helper. \(error.localizedDescription)"
                if case .failure(let operationError) = result { message = operationError.localizedDescription + "\n" + message }
                self.notice = AppNotice(kind: .warning, text: message)
                completion?(saved, false)
                return
            }
            switch result {
            case .success: completion?(saved, true)
            case .failure: completion?(saved, false)
            }
        }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    func requestLivePermission(_ permission: LiveHomeEndStatus, openSettings: Bool = false) {
        let inputMonitoring = permission == .inputMonitoring
        if inputMonitoring {
            _ = CGRequestListenEventAccess()
        } else {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        if openSettings {
            let pane = inputMonitoring ? "Privacy_ListenEvent" : "Privacy_Accessibility"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func refreshAgent() {
        let service = SMAppService.agent(plistName: agentPlistName)
        let loginEnabled = snapshot?.journal.options.automatic == true
        let status = service.status
        approvalNeeded = loginEnabled && status == .requiresApproval
        let registrationMissing = status == .notRegistered || status == .notFound
        let outdatedRegistration = status == .enabled && appBundleBuild.map {
            UserDefaults.standard.integer(forKey: loginAgentBuildKey) != $0
        } == true
        if loginEnabled, !attemptedLoginStartupRepair, registrationMissing || outdatedRegistration {
            repairLoginStartup()
        }
        loginStartupNeedsRepair = loginEnabled && registrationMissing && !repairingLoginAgent
        agentNeedsAttention = false
        liveHomeEndStatus = nil

        // Retire an older worker even if the user's only background feature
        // was the Game shortcut. The replacement exits when no service is needed.
        guard let journal = snapshot?.journal,
              journal.needsKeyboardAgent || AgentReport.running(in: paths)?.needsReplacement(
                  protocolVersion: agentProtocolVersion, bundleBuild: appBundleBuild, startedAtLogin: false
              ) == true else {
            attemptedSessionAgent = false
            agentMessage = "Off"
            return
        }
        if let report = AgentReport.current(in: paths) {
            if journal.phase == .stable && journal.wantsKeyboardReconnect {
                agentNeedsAttention = report.lastError != nil || !report.watcher
            }
            let origin = report.startedAtLogin ? "Started at login" : "Running in this session"
            agentMessage = report.lastError ?? "\(report.message) · \(origin)"
            liveHomeEndStatus = report.liveHomeEnd
            return
        }
        if sessionAgent?.isRunning == true {
            agentMessage = "Starting the keyboard service for this session…"
            return
        }
        if attemptedSessionAgent {
            agentNeedsAttention = true
            agentMessage = "The session keyboard service did not start."
            return
        }
        attemptedSessionAgent = true
        guard let executable = Bundle.main.executableURL else {
            agentNeedsAttention = true
            agentMessage = "Could not find the installed app executable."
            return
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = [sessionAgentArgument]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.sessionAgent = nil
                self?.refreshAgent()
            }
        }
        do {
            try process.run()
            sessionAgent = process
            agentMessage = "Starting the keyboard service for this session…"
        } catch {
            agentNeedsAttention = true
            agentMessage = "Could not start the session keyboard service. \(error.localizedDescription)"
        }
    }

    func prepareRemoval() {
        let previouslyActive = windowsHomeEndActive
        let shellConfigurations = TerminalShell.allCases.map { terminalHomeEnd(for: $0) }
        execute({ controller in
            _ = try controller.restoreForRemoval()
            return shellConfigurations.compactMap { configuration -> String? in
                do { try configuration.setInstalled(false); return nil }
                catch { return error.localizedDescription }
            }
        }) { [weak self] result in
            guard let self, case .success(let shellIssues) = result else { return }
            do {
                try self.manageAgent(false)
                let reminder = previouslyActive ? " Reopen Finder and affected apps to reload Home/End." : ""
                self.notice = shellIssues.isEmpty
                    ? AppNotice(kind: .success, text: "Settings restored. Quit the app, then move KeymapLikeWindows.app to Trash." + reminder)
                    : AppNotice(kind: .warning, text: "Keyboard settings restored. Review the shell settings before removing the app.\n" + shellIssues.joined(separator: "\n"))
            } catch {
                self.notice = AppNotice(kind: .warning, text: "Settings restored. Disable the login helper in System Settings before removing the app. \(error.localizedDescription)")
            }
            self.refreshTerminalHomeEnd()
            self.refreshAgent()
        }
    }

    private func configurationPreference(for shell: TerminalShell) -> String { "TerminalConfiguration.\(shell.rawValue)" }

    private func terminalHomeEnd(for shell: TerminalShell) -> TerminalHomeEnd {
        let selected = UserDefaults.standard.string(forKey: configurationPreference(for: shell))
            .map { URL(fileURLWithPath: $0) }
        return TerminalHomeEnd(paths: paths, shell: shell, startupFile: selected,
                               environment: ProcessInfo.processInfo.environment)
    }

    var terminalConfigurationPath: String {
        (terminalHomeEnd(for: terminalShell).startupFile.path as NSString).abbreviatingWithTildeInPath
    }

    var hasCustomTerminalConfiguration: Bool {
        UserDefaults.standard.string(forKey: configurationPreference(for: terminalShell)) != nil
    }

    func selectTerminalShell(_ shell: TerminalShell) {
        terminalShell = shell
        terminalHomeEndStatus = nil
        terminalHomeEndNotice = nil
        refreshTerminalHomeEnd()
    }

    func chooseTerminalConfiguration() {
        let shell = terminalShell
        let panel = NSOpenPanel()
        panel.message = "Choose the configuration file used by \(shell.name)."
        panel.showsHiddenFiles = true
        panel.directoryURL = terminalHomeEnd(for: shell).startupFile.deletingLastPathComponent()
        panel.begin { [weak self] response in
            guard response == .OK, let path = panel.url?.path else { return }
            Task { @MainActor in
                guard let self else { return }
                UserDefaults.standard.set(path, forKey: self.configurationPreference(for: shell))
                if self.terminalShell == shell { self.selectTerminalShell(shell) }
            }
        }
    }

    func useDefaultTerminalConfiguration() {
        UserDefaults.standard.removeObject(forKey: configurationPreference(for: terminalShell))
        selectTerminalShell(terminalShell)
    }

    func refreshTerminalHomeEnd() {
        let shell = terminalShell
        let terminal = terminalHomeEnd(for: shell)
        queue.async { [weak self] in
            let outcome = Result { try terminal.status() }
            DispatchQueue.main.async {
                guard let self, self.terminalShell == shell,
                      self.terminalHomeEnd(for: shell).startupFile == terminal.startupFile else { return }
                switch outcome {
                case .success(let status): self.terminalHomeEndStatus = status
                case .failure(let error):
                    self.terminalHomeEndStatus = nil
                    self.terminalHomeEndNotice = AppNotice(kind: .warning, text: error.localizedDescription)
                }
            }
        }
    }

    func setTerminalHomeEnd(_ installed: Bool) {
        let terminal = terminalHomeEnd(for: terminalShell)
        terminalHomeEndNotice = nil
        execute({ _ in try terminal.setInstalled(installed) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let status):
                self.terminalHomeEndStatus = status
                self.terminalHomeEndNotice = AppNotice(kind: .success, text: installed
                    ? "Open a new \(terminal.shell.name) tab to load Home / End."
                    : "\(terminal.shell.name) Home / End removed. Open a new tab to use its original bindings.")
            case .failure(let error):
                self.terminalHomeEndNotice = AppNotice(kind: .warning, text: error.localizedDescription)
            }
        }
    }

    func openAppleTerminalProfile() {
        guard let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            terminalHomeEndNotice = AppNotice(kind: .warning, text: "Could not find macOS Terminal.")
            return
        }
        let paths = paths
        execute({ _ in try AppleTerminalProfile.write(in: paths, terminalBundle: bundle) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let profile):
                if NSWorkspace.shared.open(profile) {
                    self.terminalHomeEndNotice = AppNotice(kind: .information, text: "For future Terminal windows, set Keymap Like Windows Home End as the default in Terminal → Settings → Profiles.")
                } else {
                    self.terminalHomeEndNotice = AppNotice(kind: .warning, text: "Could not open the generated Terminal profile.")
                }
            case .failure(let error):
                self.terminalHomeEndNotice = AppNotice(kind: .warning, text: error.localizedDescription)
            }
        }
    }

    func scanKeyboardDefaults(restoringProfile: Bool) {
        guard !working else { return }
        keyboardResetReview = nil
        keyboardResetNotice = nil
        execute({ controller in
            if restoringProfile { _ = try controller.select(.off) }
            return try controller.reviewKeyboardDefaults()
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let review): self.keyboardResetReview = review
            case .failure: self.keyboardResetNotice = self.notice
            }
        }
    }

    func resetKeyboardDefaults() {
        guard !working, let review = keyboardResetReview else { return }
        keyboardResetReview = nil
        keyboardResetNotice = nil
        keyboardResetBackup = nil
        execute({ try $0.resetKeyboardDefaults(reviewed: review) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let backup):
                self.keyboardResetBackup = backup
                let reminder = review.bindings.present ? " Reopen Finder and other affected apps to reload their key bindings." : ""
                let message = AppNotice(kind: .success, text: "The reviewed keyboard settings were cleared and verified." + reminder)
                self.keyboardResetNotice = message
                self.notice = message
            case .failure:
                self.keyboardResetNotice = self.notice
            }
        }
    }
}

let profileAccent = Color(red: 0.13, green: 0.34, blue: 0.77)

private struct LiveHomeEndControls: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let state = model.snapshot?.journal, state.phase == .stable, state.mode.isPreset,
           state.activeOptions.preset(for: state.mode).homeEnd {
            if state.wantsLiveHomeEnd {
                ViewThatFits(in: .horizontal) {
                    HStack { statusLabel; Spacer(); action }
                    VStack(alignment: .leading, spacing: 6) { statusLabel; action }
                }
                .font(.callout)
            } else {
                HStack {
                    Text("Home / End uses AppKit bindings").foregroundStyle(.secondary)
                    Spacer()
                    Button("Enable Live…") { model.enableLiveHomeEnd() }
                }
                .font(.callout)
            }
        }
    }

    private var statusLabel: some View {
        let active = model.liveHomeEndStatus == .active
        let text = model.liveHomeEndStatus?.detail ?? model.agentMessage
        return Label(active ? "Live Home / End active" : text, systemImage: active ? "checkmark.circle.fill" : "keyboard")
            .foregroundStyle(active ? Color.green : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var action: some View {
        switch model.liveHomeEndStatus {
        case .accessibility:
            Button("Allow Accessibility…") { model.requestLivePermission(.accessibility, openSettings: true) }
                .help("If the switch is already on and Live Home / End is still unavailable, remove and re-add the installed app in Accessibility settings.")
        case .inputMonitoring:
            Button("Allow Input Monitoring…") { model.requestLivePermission(.inputMonitoring, openSettings: true) }
        case .unavailable:
            Button("Refresh") { model.refresh() }
        default:
            if model.agentNeedsAttention {
                Button("Retry session service") { model.retrySessionAgent() }
            }
        }
    }
}

private extension Mode {
    var icon: String {
        switch self {
        case .windows, .presetA: return "keyboard"
        case .game: return "gamecontroller"
        case .off: return "arrow.uturn.backward"
        }
    }

    var help: String {
        switch self {
        case .windows, .presetA: return "Apply \(title) keyboard assignments"
        case .game: return "Apply the game profile"
        case .off: return "Restore the settings in place before this app applied its profile"
        }
    }
}

private struct ProfileButtonStyle: ButtonStyle {
    let selected: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(profileAccent)
                } else if enabled && (hovering || configuration.isPressed) {
                    RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.07))
                }
            }
            .opacity(enabled && !configuration.isPressed ? 1 : 0.65)
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .onHover { hovering = $0 }
    }
}

private struct NoticeBanner: View {
    let notice: AppNotice

    private var appearance: (icon: String, color: Color) {
        switch notice.kind {
        case .information: return ("info.circle", .secondary)
        case .warning: return ("exclamationmark.triangle.fill", .orange)
        case .success: return ("checkmark.circle.fill", .green)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: appearance.icon)
                .foregroundStyle(appearance.color)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(notice.text).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, maxHeight: 108, alignment: .leading)
        }
        .font(.callout)
        .padding(10)
        .background(appearance.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct KeyboardDefaultsView: View {
    @ObservedObject var model: AppModel

    private var originalReady: Bool { model.snapshot?.journal.allowsKeyboardReset == true }

    private static let keyNames: [UInt64: String] = [
        0x700000028: "Return", 0x700000029: "Escape", 0x70000002B: "Tab",
        0x700000039: "Caps Lock", 0x70000004A: "Home", 0x70000004D: "End",
        0x7000000E0: "Left Control", 0x7000000E1: "Left Shift", 0x7000000E2: "Left Option", 0x7000000E3: "Left Command",
        0x7000000E4: "Right Control", 0x7000000E5: "Right Shift", 0x7000000E6: "Right Option", 0x7000000E7: "Right Command"
    ]

    private func keyName(_ usage: UInt64) -> String {
        if let name = Self.keyNames[usage] { return name }
        if (0x700000004...0x70000001D).contains(usage), let letter = UnicodeScalar(UInt32(usage - 0x700000004 + 65)) {
            return String(letter)
        }
        return String(format: "Key 0x%llX", usage)
    }

    private func savedKeyName(_ code: NSNumber) -> String {
        if code.int64Value < 0 { return "Key \(code.stringValue)" }
        return keyName(code.uint64Value)
    }

    @ViewBuilder private func reviewContent(_ review: KeyboardResetReview) -> some View {
        if !review.blockers.isEmpty {
            NoticeBanner(notice: AppNotice(kind: .warning, text: review.blockers.joined(separator: "\n\n")))
        }
        if !review.hasChanges {
            Text("No native keyboard customizations found in the scan.")
        }

        let mappedKeyboards = review.keyboards.filter { !$0.map.isEmpty }
        if !mappedKeyboards.isEmpty {
            Text("Live Keyboard Maps").fontWeight(.semibold)
            ForEach(mappedKeyboards, id: \.id) { keyboard in
                VStack(alignment: .leading, spacing: 3) {
                    Text(keyboard.name)
                    ForEach(keyboard.map.keys.sorted(), id: \.self) { source in
                        if let input = UInt64(source), let output = keyboard.map[source] {
                            Text("\(keyName(input)) → \(keyName(output))").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }

        if !review.modifiers.isEmpty {
            Text("Saved Modifier Keys").fontWeight(.semibold)
            ForEach(Array(review.modifiers.enumerated()), id: \.offset) { _, setting in
                VStack(alignment: .leading, spacing: 3) {
                    let scope = setting.scope == .current ? "This Mac" : "All hosts"
                    let device = String(setting.key.dropFirst(SavedModifierMapping.prefix.count))
                    Text("\(scope) · device \(device)")
                    if let pairs = setting.value as? [[String: Any]] {
                        ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                            if let input = pair["HIDKeyboardModifierMappingSrc"] as? NSNumber,
                               let output = pair["HIDKeyboardModifierMappingDst"] as? NSNumber {
                                Text("\(savedKeyName(input)) → \(savedKeyName(output))").foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("Custom value recorded as-is in the backup.").foregroundStyle(.secondary)
                    }
                }
            }
        }

        if review.bindings.present {
            Text("Cocoa Key Bindings").fontWeight(.semibold)
            if let entries = try? BindingFile.entries(review.bindings) {
                let count = entries.count == 1 ? "1 custom entry" : "\(entries.count) custom entries"
                Text("Removes DefaultKeyBinding.dict (\(count)).")
                    .foregroundStyle(.secondary)
            } else {
                Text("DefaultKeyBinding.dict could not be read as a dictionary. The backup will contain the exact file.")
                    .foregroundStyle(.secondary)
            }
        }

        if let handlers = review.keyboardHandlers {
            if !handlers.isEmpty {
                Text("Apps With Active Keyboard Handlers").fontWeight(.semibold)
                Text(handlers.joined(separator: ", ")).foregroundStyle(.secondary)
                Text("These processes can intercept keyboard input. Review their settings if keys still behave differently.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("macOS could not list active keyboard handlers.").foregroundStyle(.secondary)
        }
        if review.hasChanges {
            Text("macOS reports keyboard settings without recording which app wrote each mapping.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mac Keyboard Defaults").font(.headline)
            Text("Review and clear remapped keys on connected keyboards, saved modifier settings, and your Cocoa key bindings.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !originalReady && model.snapshot != nil {
                Text("Restore this app’s profile to review the keyboard settings that were there before it.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(originalReady ? "Scan Keyboard Settings" : "Restore Original & Scan") {
                    model.scanKeyboardDefaults(restoringProfile: !originalReady)
                }
                .disabled(model.working || model.snapshot == nil)
                if model.working { ProgressView().controlSize(.small) }
                Spacer()
                if let backup = model.keyboardResetBackup {
                    Button("Show Backup") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let notice = model.keyboardResetNotice { NoticeBanner(notice: notice) }
                    if let review = model.keyboardResetReview, originalReady {
                        reviewContent(review)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .font(.callout)
        .padding(.horizontal, 4)
    }
}

private struct HomeEndExclusions: View {
    @Binding var apps: [String: String]?
    @State private var error: String?

    var body: some View {
        DisclosureGroup("Excluded apps (\(apps?.count ?? 0))") {
            Text("Keep the app’s own Home and End shortcuts. Save to apply changes.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach((apps ?? [:]).keys.sorted(), id: \.self) { id in
                HStack {
                    Text(apps?[id] ?? id).lineLimit(1).help(id)
                    Spacer()
                    Button("Remove") {
                        apps?[id] = nil
                        if apps?.isEmpty == true { apps = nil }
                    }
                }
            }
            Button("Exclude App…", action: chooseApps)
            if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        var selected = apps ?? [:]
        error = nil
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                error = "An app without a bundle identifier was skipped."
                continue
            }
            selected[id.lowercased()] = url.deletingPathExtension().lastPathComponent
        }
        apps = selected.isEmpty ? nil : selected
    }
}

struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case preferences = "Preferences"
        case details = "Details"
        case macDefaults = "Mac Defaults"
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @State private var baseline: Options
    @State private var draft: Options
    @State private var attemptedSave = false
    @State private var tab: Tab
    @State private var removePresented = false
    @State private var resetPresented = false
    @State private var editingPreset: Mode
    @State private var selectedKeyboard: String?

    private var canResetKeyboard: Bool {
        guard !model.working, model.snapshot?.journal.allowsKeyboardReset == true,
              let review = model.keyboardResetReview else { return false }
        return review.hasChanges && review.blockers.isEmpty
    }

    init(model: AppModel, options: Options, initialTab: Tab = .preferences) {
        self.model = model
        _baseline = State(initialValue: options)
        _draft = State(initialValue: options)
        _tab = State(initialValue: initialTab)
        _editingPreset = State(initialValue: model.snapshot?.journal.mode == .presetA ? .presetA : .windows)
    }

    private var preferences: some View {
        Form {
            Section("Keyboard options") {
                Picker("Preset-GL external keys", selection: Binding(get: { draft.keyboardOrder }, set: {
                    draft.externalKeyboardOrder = $0
                })) {
                    ForEach(ExternalKeyboardOrder.allCases, id: \.self) { order in Text(order.title).tag(order) }
                }
                DisclosureGroup("Keyboard-specific overrides") {
                    Picker("Slot", selection: $editingPreset) {
                        Text("A").tag(Mode.windows)
                        Text("B").tag(Mode.presetA)
                    }
                    .pickerStyle(.segmented)
                    if editingPreset == .presetA {
                        Toggle("Home / End to line edges", isOn: Binding(get: { editedPreset.homeEnd }, set: { value in
                            editPreset { $0.homeEnd = value }
                        }))
                    }
                    if !keyboardModels.isEmpty {
                        Picker("Keyboard", selection: $selectedKeyboard) {
                            Text("Choose a keyboard").tag(nil as String?)
                            ForEach(keyboardModels.keys.sorted(), id: \.self) { id in
                                Text(keyboardModels[id] ?? id).tag(Optional(id))
                            }
                        }
                        if let id = selectedKeyboard, let name = keyboardModels[id] {
                            if editedPreset.order != nil && id != "built-in" &&
                                model.snapshot?.devices.contains(where: { $0.overrideID == id && $0.builtIn == true }) != true {
                                Picker("Preset-GL key order", selection: Binding(
                                    get: { editedPreset.overrides[id]?.externalOrder },
                                    set: { order in editOverride(id: id, name: name) { $0.externalOrder = order } }
                                )) {
                                    Text("Use preset").tag(nil as ExternalKeyboardOrder?)
                                    ForEach(ExternalKeyboardOrder.allCases, id: \.self) { order in
                                        Text(order.title).tag(Optional(order))
                                    }
                                }
                            }
                            ForEach(PresetKey.allCases, id: \.self) { key in
                                Picker(key.rawValue, selection: overrideBinding(for: key, id: id, name: name)) {
                                    Text("Use preset").tag(nil as PresetKey?)
                                    ForEach(key.destinations, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                                }
                            }
                        }
                    }
                }
            }
            Section("Live Home / End") {
                Toggle("Detect editable text across apps", isOn: Binding(
                    get: { draft.liveHomeEnd == true }, set: { draft.liveHomeEnd = $0 }
                ))
                .help("Uses Accessibility to recognize editable text. Keeps native keys in secure fields, detected terminals and unknown controls.")
                if draft.liveHomeEnd == true {
                    HomeEndExclusions(apps: $draft.excludedHomeEndApps)
                }
                if draft.liveHomeEnd == true, let status = model.liveHomeEndStatus {
                    Text(status.detail).font(.callout).foregroundStyle(.secondary)
                    if status == .accessibility || status == .inputMonitoring {
                        Button(status == .accessibility ? "Allow Accessibility…" : "Allow Input Monitoring…") {
                            model.requestLivePermission(status, openSettings: true)
                        }
                    }
                }
            }
            Section("Terminal Home / End") {
                Text("Use Fn+← and Fn+→ to move within an interactive shell command line.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Shell", selection: Binding(get: { model.terminalShell }, set: model.selectTerminalShell)) {
                    ForEach(TerminalShell.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                LabeledContent("Configuration", value: model.terminalConfigurationPath)
                if let status = model.terminalHomeEndStatus {
                    switch status {
                    case .missing:
                        Button("Install \(model.terminalShell.name) Home / End") { model.setTerminalHomeEnd(true) }
                    case .installed:
                        Button("Remove \(model.terminalShell.name) Home / End") { model.setTerminalHomeEnd(false) }
                    case .updateAvailable:
                        Button("Update \(model.terminalShell.name) Home / End") { model.setTerminalHomeEnd(true) }
                    }
                    if status == .installed {
                        Button("Open macOS Terminal Profile…") { model.openAppleTerminalProfile() }
                    }
                }
                if model.terminalHomeEndStatus == nil || model.terminalHomeEndStatus == .missing {
                    Button("Choose Configuration File…") { model.chooseTerminalConfiguration() }
                    if model.hasCustomTerminalConfiguration {
                        Button("Use Default Configuration File") { model.useDefaultTerminalConfiguration() }
                    }
                }
                if let notice = model.terminalHomeEndNotice { NoticeBanner(notice: notice) }
            }
            .onAppear { model.refreshTerminalHomeEnd() }
            Section("Background helper") {
                Toggle("Reapply at login", isOn: $draft.automatic)
                if model.approvalNeeded {
                    Button("Allow in System Settings…") { model.openLoginSettings() }
                } else if draft.automatic {
                    Button("Repair login startup") { model.repairLoginStartup() }
                }
            }
            Section("Game options") {
                Toggle("Keep selected AirPods output active", isOn: $draft.airPods)
                    .help("Play silent audio through the selected AirPods while Game is active.")
                Toggle("Disable AWDL (advanced)", isOn: $draft.awdl)
                Text("Changes apply when Game is active. AWDL requires administrator approval and can affect AirDrop and Continuity.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .disabled(model.working)
    }

    private var editedPreset: KeyboardPreset { draft.preset(for: editingPreset) }

    private var keyboardModels: [String: String] {
        var models = editedPreset.overrides.mapValues(\.name)
        for keyboard in model.snapshot?.devices ?? [] {
            if let id = keyboard.overrideID { models[id] = keyboard.name }
        }
        return models
    }

    private func editPreset(_ update: (inout KeyboardPreset) -> Void) {
        var preset = editedPreset
        update(&preset)
        draft.setPreset(preset, for: editingPreset)
    }

    private func overrideBinding(for key: PresetKey, id: String, name: String) -> Binding<PresetKey?> {
        Binding(get: { editedPreset.overrides[id]?.keys[key] }, set: { output in
            editOverride(id: id, name: name) { $0.keys[key] = output }
        })
    }

    private func editOverride(id: String, name: String, _ update: (inout KeyboardOverride) -> Void) {
        editPreset { preset in
            var value = preset.overrides[id] ?? KeyboardOverride(name: name)
            update(&value)
            preset.overrides[id] = value.isEmpty ? nil : value
        }
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let snapshot = model.snapshot {
                    ForEach(snapshot.features) { feature in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: feature.level == .ok ? "checkmark.circle.fill" : feature.level == .attention ? "exclamationmark.circle" : "minus.circle")
                                .foregroundStyle(feature.level == .ok ? Color.green : feature.level == .attention ? Color.orange : Color.secondary)
                                .accessibilityHidden(true)
                            Text(feature.name).fontWeight(.medium)
                            Spacer()
                            Text(feature.detail).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Divider()
                    LiveHomeEndControls(model: model)
                    Text("Keyboard service").fontWeight(.medium)
                    Text(model.agentMessage).foregroundStyle(.secondary)
                    if model.agentNeedsAttention {
                        Button("Retry session service") { model.retrySessionAgent() }
                    }
                    if model.approvalNeeded {
                        Button("Approve login startup…") { model.openLoginSettings() }
                    } else if snapshot.journal.options.automatic {
                        Button("Repair login startup") { model.repairLoginStartup() }
                    }
                    if !snapshot.alerts.isEmpty {
                        Divider()
                        ForEach(Array(snapshot.alerts.enumerated()), id: \.offset) { _, alert in
                            Text(alert).foregroundStyle(.secondary)
                        }
                    }
                }
                if let notice = model.notice { NoticeBanner(notice: notice) }
            }
            .font(.callout)
            .textSelection(.enabled)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases, id: \.self) { screen in
                    Button(screen.rawValue) { tab = screen }
                        .buttonStyle(ProfileButtonStyle(selected: tab == screen))
                        .accessibilityAddTraits(tab == screen ? .isSelected : [])
                }
            }
            .padding(4)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Settings")

            Group {
                switch tab {
                case .preferences: preferences
                case .details: details
                case .macDefaults: KeyboardDefaultsView(model: model)
                }
            }
            .frame(maxHeight: .infinity)

            if tab == .preferences, attemptedSave, let notice = model.notice, notice.kind == .warning {
                NoticeBanner(notice: notice)
            }
            HStack {
                switch tab {
                case .preferences:
                    Button("Restore & Prepare to Remove…") { removePresented = true }
                        .disabled(model.working || model.snapshot == nil)
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }
                    Button("Save") {
                        attemptedSave = true
                        model.save(draft, editedFrom: baseline) { stored, success in
                            if success { dismiss() }
                            else {
                                draft = stored.applyingPreferences(draft, editedFrom: baseline)
                                baseline = stored
                            }
                        }
                    }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.working || model.snapshot == nil)
                case .details:
                    Button("Refresh") { model.refresh() }.disabled(model.working)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                case .macDefaults:
                    Button("Reset Keyboard Defaults…", role: .destructive) { resetPresented = true }
                        .tint(.red)
                        .disabled(!canResetKeyboard)
                        .alert("Reset Mac keyboard defaults?", isPresented: $resetPresented) {
                            Button("Cancel", role: .cancel) { }
                            Button("Reset Keyboard Defaults", role: .destructive) { model.resetKeyboardDefaults() }
                        } message: {
                            Text("This clears the keyboard customizations in your scan, including existing custom bindings. A backup is saved first. Recovering those customizations requires manual restoration.")
                        }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(model.working)
                }
            }
        }
        .tint(profileAccent)
        .padding(16)
        .frame(width: 500, height: sheetHeight)
        .alert("Restore settings before removing?", isPresented: $removePresented) {
            Button("Cancel", role: .cancel) { }
            Button("Restore & Disable Helper", role: .destructive) {
                model.prepareRemoval()
                dismiss()
            }
        } message: {
            Text("This restores the changes made by Keymap Like Windows and unregisters its login helper. Keep the recovery files for future reference.")
        }
    }

    private var sheetHeight: CGFloat {
        if tab == .macDefaults { return 480 }
        return 430
    }
}

struct MainView: View {
    private enum Sheet: Hashable, Identifiable {
        case settings, layout(Mode)
        var id: Self { self }
    }

    @ObservedObject var model: AppModel
    let appIcon: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: Sheet?
    @State private var emphasizeVerification = false

    private var state: Journal? { model.snapshot?.journal }
    private var recovery: Bool { state.map { $0.phase != .stable } ?? false }
    private var controlsAvailable: Bool { state != nil && !model.working }
    private var homeEnd: Binding<Bool> {
        Binding(get: {
            guard let state else { return true }
            return state.mode.isPreset ? state.activeOptions.preset(for: state.mode).homeEnd : state.options.homeEnd
        }, set: { model.changeHomeEnd($0) })
    }

    private var profileStatus: AppNotice? {
        guard !recovery, let snapshot = model.snapshot else { return nil }
        switch snapshot.journal.mode {
        case .windows, .presetA:
            let slot = snapshot.journal.mode
            let preset = snapshot.journal.activeOptions.preset(for: slot)
            if preset != snapshot.journal.options.preset(for: slot) {
                return AppNotice(kind: .information, text: "Select Slot \(slot.slotLetter) to apply saved changes")
            }
            guard let readback = snapshot.keyboardReadback else {
                if !preset.hasKeyboardMappings {
                    return AppNotice(kind: .information, text: preset.homeEnd ? "Home / End selected" : "Slot B is empty")
                }
                return AppNotice(kind: .warning, text: "Keymap readback unavailable")
            }
            guard readback.total > 0 else {
                return snapshot.devices.isEmpty ? AppNotice(kind: .warning, text: "No keyboards connected")
                    : AppNotice(kind: .information, text: "Waiting for a keyboard with saved overrides")
            }
            if readback.allMatch {
                return AppNotice(kind: .success, text: "Modifier keys verified · \(readback.matching)/\(readback.total)")
            }
            return AppNotice(kind: .warning, text: "Keymap match · \(readback.matching)/\(readback.total)")
        case .game:
            if snapshot.features.contains(where: { $0.level == .attention }) {
                return AppNotice(kind: .warning, text: "Game selected · See Details")
            }
            return AppNotice(kind: .success, text: "Game settings verified")
        case .off:
            return AppNotice(kind: .information, text: "Original settings restored")
        }
    }

    private var profileFeedback: some View {
        HStack(spacing: 6) {
            if let applying = model.applyingMode {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(applying == .off ? "Restoring Original…" : "Applying \(applying.title)…")
            } else if let status = profileStatus {
                let symbol = status.kind == .success ? "checkmark.circle.fill"
                    : status.kind == .warning ? "exclamationmark.triangle" : "circle"
                let color = status.kind == .success ? Color.green : status.kind == .warning ? Color.orange : Color.secondary
                Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                Text(status.text)
                    .help(state?.mode.isPreset == true ? "Keymap status uses macOS HID readback. Test Keys shows the delivered input." : status.text)
            }
        }
        .font(.callout)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(emphasizeVerification && profileStatus?.kind != .warning ? profileAccent.opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: emphasizeVerification)
        .accessibilityElement(children: .combine)
    }

    private var visibleNotice: AppNotice? {
        if recovery {
            return AppNotice(kind: .warning, text: "Restoration required. Choose Original to retry.")
        }
        if let notice = model.notice, notice.kind != .information { return notice }
        if let error = state?.error { return AppNotice(kind: .warning, text: error) }
        if model.approvalNeeded {
            return AppNotice(kind: .information, text: "Automatic startup at login needs approval in Settings.")
        }
        if model.loginStartupNeedsRepair {
            return AppNotice(kind: .warning, text: "Automatic startup needs repair. See Settings → Preferences.")
        }
        if model.agentNeedsAttention && state?.wantsLiveHomeEnd != true {
            return AppNotice(kind: .warning, text: "Keyboard service needs attention. See Settings → Details.")
        }
        if model.snapshot?.features.contains(where: {
            $0.level == .attention && state?.mode != .game && (state?.mode.isPreset != true || $0.name != "Modifier keys")
        }) == true {
            return AppNotice(kind: .warning, text: "Some settings need verification. See Settings → Details.")
        }
        return model.notice
    }

    private var profiles: some View {
        let options = state?.options ?? Options()
        let gameActive = state?.mode == .game && !recovery
        return HStack(spacing: 8) {
            ForEach([Mode.windows, .presetA], id: \.self) { slot in
                let preset = options.preset(for: slot)
                PresetSlotTile(slot: slot, preset: preset, keycaps: preset.order ?? options.keyboardOrder,
                               active: state?.mode == slot && preset.isConfigured && !recovery,
                               apply: { model.choose(slot) }, edit: { sheet = .layout(slot) })
            }

            Button { model.choose(.game) } label: {
                VStack(spacing: 7) {
                    Image(systemName: Mode.game.icon)
                        .font(.system(size: 19, weight: .medium))
                        .frame(height: 25)
                    Text(Mode.game.title).font(.caption.weight(.medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(gameActive ? Color.white : Color.primary)
                .background(gameActive ? profileAccent : Color.primary.opacity(0.055),
                            in: RoundedRectangle(cornerRadius: 10))
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .frame(width: 88)
            .help(Mode.game.help)
            .accessibilityAddTraits(gameActive ? .isSelected : [])
        }
        .frame(height: 85)
        .disabled(!controlsAvailable || recovery)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                if let appIcon {
                    Image(nsImage: appIcon).resizable().interpolation(.high)
                        .frame(width: 38, height: 38)
                        .accessibilityHidden(true)
                }
                Text(appName).font(.system(size: 20, weight: .semibold))
                Spacer()
                if model.working && model.applyingMode == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Working")
                }
                Button {
                    sheet = .settings
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .disabled(!controlsAvailable)
                .keyboardShortcut(",", modifiers: .command)
            }

            profiles

            HStack {
                Spacer()
                Button { model.choose(.off) } label: {
                    Label(Mode.off.title, systemImage: Mode.off.icon)
                }
                .disabled(!controlsAvailable || (state?.mode == .off && !recovery))
                .help(Mode.off.help)
            }

            HStack {
                profileFeedback
                Spacer()
                Button(model.openingKeyTester ? "Opening Test Keys…" : "Test Keys…") { model.openTestKeys() }
                    .disabled(model.working || model.openingKeyTester)
            }

            if let state, state.mode != .off, !state.options.automatic, !recovery {
                Button("Reapply at login is off · Settings") { sheet = .settings }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(!controlsAvailable)
            }

            if state?.mode == .game {
              Group {
                Toggle("Keep selected AirPods output active", isOn: Binding(
                    get: { state?.activeOptions.airPods ?? false }, set: { model.changeGameOption(airPods: $0) }
                ))
                Toggle("Disable AWDL", isOn: Binding(
                    get: { state?.activeOptions.awdl ?? false }, set: { model.changeGameOption(awdl: $0) }
                ))
                .help("Changing AWDL may require administrator approval.")
              }
              .disabled(!controlsAvailable || recovery)
            } else {
              HStack {
                Text("Home / End to line edges").accessibilityHidden(true)
                Spacer()
                Toggle("Home / End to line edges", isOn: homeEnd)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(profileAccent)
                    .disabled(!controlsAvailable || recovery)
                    .help("Applies in the selected keyboard preset.")
              }
              .padding(.horizontal, 3)
              LiveHomeEndControls(model: model).disabled(!controlsAvailable || recovery)
            }

            if let visibleNotice {
                NoticeBanner(notice: visibleNotice)
                if state == nil {
                    Button("Retry") { model.refresh() }.disabled(model.working)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: 450)
        .sheet(item: $sheet) { presented in
            if let options = state?.options {
                switch presented {
                case .settings: SettingsView(model: model, options: options)
                case .layout(let slot): PresetLayoutEditor(model: model, slot: slot, options: options)
                }
            }
        }
        .task(id: model.verifiedModeChange) {
            emphasizeVerification = model.verifiedModeChange != nil
            guard emphasizeVerification else { return }
            do { try await Task.sleep(nanoseconds: 800_000_000) }
            catch { return }
            emphasizeVerification = false
        }
        .onAppear { if model.snapshot == nil && !model.working { model.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh(preservingNotice: true)
        }
    }
}

@MainActor final class Lifecycle: NSObject, NSApplicationDelegate {
    var busy: () -> Bool = { false }
    var openMainWindow: (() -> Void)?
    weak var mainWindow: NSWindow?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The durable journal supports recovery after a Force Quit or power loss.
        if busy() { NSSound.beep(); return .terminateCancel }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !busy() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let openMainWindow else { return true }
        if sender.isHidden { sender.unhide(nil) }
        if let window = mainWindow, window.isVisible || window.isMiniaturized {
            bringToFront(window, in: sender)
        } else {
            openMainWindow()
        }
        return false
    }

    func bringToFront(_ window: NSWindow, in sender: NSApplication) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        if #available(macOS 14, *) { sender.activate() }
        else { sender.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.attachedSheet?.makeKeyAndOrderFront(nil)
        // Launchers can open the window before handing over app activation.
        // Raise the window at its normal level during the handoff.
        if !sender.isActive {
            window.orderFrontRegardless()
            window.attachedSheet?.orderFrontRegardless()
        }
    }
}

#if !PREVIEW_RENDER
@main enum KeymapEntry {
    @MainActor static func main() {
        if Bundle.main.bundleIdentifier == testKeysBundleIdentifier {
            TestKeysApp.main()
        } else if CommandLine.arguments.contains(loginAgentArgument) {
            AgentMain.run(startedAtLogin: true)
        } else if CommandLine.arguments.contains(sessionAgentArgument) {
            AgentMain.run(startedAtLogin: false)
        } else {
            KeymapLikeWindowsApp.main()
        }
    }
}

private struct TestKeysApp: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var lifecycle
    @StateObject private var keys = KeyTestState()

    var body: some Scene {
        Window("Test Keys", id: "test-keys") {
            KeyTestView(model: keys)
                .onAppear { keys.startReadingKeymaps() }
                .onDisappear { keys.stopReadingKeymaps() }
                .onReceive(DistributedNotificationCenter.default().publisher(for: stateChanged)) { _ in keys.readKeymaps() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in keys.readKeymaps() }
        }
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) { } }
    }
}

private struct KeymapLikeWindowsApp: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var lifecycle
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window(appName, id: "main") {
            MainWindowContent(lifecycle: lifecycle, model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) { } }
    }
}

private struct MainWindowContent: View {
    @Environment(\.openWindow) private var openWindow
    let lifecycle: Lifecycle
    @ObservedObject var model: AppModel
    private let appIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))

    var body: some View {
        MainView(model: model, appIcon: appIcon)
            .padding(.top, 16)
            .background(MainWindowReference(lifecycle: lifecycle))
            .onAppear {
                lifecycle.busy = { [model] in model.working }
                lifecycle.openMainWindow = { [openWindow] in openWindow(id: "main") }
                DispatchQueue.main.async { [weak lifecycle = lifecycle] in
                    guard let lifecycle, let window = lifecycle.mainWindow, window.isVisible else { return }
                    lifecycle.bringToFront(window, in: NSApp)
                }
            }
    }
}

private struct MainWindowReference: NSViewRepresentable {
    let lifecycle: Lifecycle

    func makeNSView(context: Context) -> WindowView { WindowView(lifecycle: lifecycle) }
    func updateNSView(_ view: WindowView, context: Context) { }

    final class WindowView: NSView {
        weak var lifecycle: Lifecycle?

        init(lifecycle: Lifecycle) {
            self.lifecycle = lifecycle
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.collectionBehavior.remove(.canJoinAllSpaces)
            window.collectionBehavior.insert(.moveToActiveSpace)
            lifecycle?.mainWindow = window
        }
    }
}
#endif
