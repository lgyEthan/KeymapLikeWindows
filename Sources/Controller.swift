import Foundation

extension Options {
    // A preferences sheet can stay open across mode switches and changes made
    // by another window. Apply the controls edited in that sheet to the latest
    // journal, including individual keys within a model override.
    func applyingPreferences(_ draft: Options, editedFrom baseline: Options) -> Options {
        var result = self
        func apply<Value: Equatable>(_ path: WritableKeyPath<Options, Value>) {
            if draft[keyPath: path] != baseline[keyPath: path] { result[keyPath: path] = draft[keyPath: path] }
        }
        apply(\.automatic)
        apply(\.shortcut)
        apply(\.airPods)
        apply(\.awdl)
        apply(\.slackHomeEnd)
        if draft.keyboardOrder != baseline.keyboardOrder {
            result.externalKeyboardOrder = draft.keyboardOrder
            if result.presetA?.order != nil { result.presetA?.order = draft.keyboardOrder }
        }

        for slot in [Mode.windows, .presetA] {
            let original = baseline.preset(for: slot), edited = draft.preset(for: slot)
            var preset = result.preset(for: slot)
            let previous = preset
            if edited.homeEnd != original.homeEnd { preset.homeEnd = edited.homeEnd }
            for id in Set(original.overrides.keys).union(edited.overrides.keys) {
                let before = original.overrides[id], after = edited.overrides[id]
                guard before != after else { continue }
                var value = preset.overrides[id] ?? KeyboardOverride(name: after?.name ?? before?.name ?? id)
                for key in PresetKey.allCases where before?.keys[key] != after?.keys[key] {
                    value.keys[key] = after?.keys[key]
                }
                if before?.externalOrder != after?.externalOrder { value.externalOrder = after?.externalOrder }
                preset.overrides[id] = value.isEmpty ? nil : value
            }
            if previous != preset { result.setPreset(preset, for: slot) }
        }
        return result
    }
}

// A controller is handed to one serial worker queue in each process. Every
// journal operation also uses the interprocess flock; the system backend has
// immutable paths. No mutable mode state is held in the controller itself.
final class Controller: @unchecked Sendable {
    let store: Store
    let backend: Backend
    let binding: BindingFile
    private let notify: Bool

    init(paths: Paths, backend: Backend, notify: Bool = true) {
        store = Store(paths); self.backend = backend; binding = BindingFile(path: paths.bindings); self.notify = notify
    }

    private func changed() {
        if notify { DistributedNotificationCenter.default().postNotificationName(stateChanged, object: nil, userInfo: nil, deliverImmediately: true) }
    }
    func state(create: Bool = false) throws -> Journal { try store.withLock { try store.load(create: create) } }

    func select(_ target: Mode, origin: Origin = .app) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load(create: origin == .app)
            return try switchLocked(&s, to: target, origin: origin, force: origin == .app)
        }
    }

    func assignLayout(_ layout: PresetLayout, to slot: Mode) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var state = try store.load(create: true)
            guard slot.isPreset, state.phase == .stable else {
                throw KLFailure("Restore the current profile before assigning a layout.")
            }
            guard layout != .unassigned || slot == .presetA else {
                throw KLFailure("Choose a layout for Slot A.")
            }

            var options = state.options
            var preset = options.preset(for: slot)
            preset.layout = layout
            options.setPreset(preset, for: slot)

            if layout == .unassigned && (state.mode != slot || !preset.isConfigured) {
                if state.mode == slot { _ = try switchLocked(&state, to: .off, origin: .app, force: false) }
                if !preset.isConfigured && state.returnMode == slot { state.returnMode = .off }
                state.options = options
                try store.save(&state)
                return state
            }
            return try switchLocked(&state, to: slot, origin: .app, force: true, assignedOptions: options)
        }
    }

    func toggleFromShortcut(expectedRevision: UInt64? = nil) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load()
            // A key may be held across a manual mode change or a queued device refresh.
            if let expectedRevision, s.revision != expectedRevision { return s }
            guard s.options.shortcut, s.phase == .stable else { throw KLFailure("Shortcut is disabled or restoration is required. Open the app.") }
            return try switchLocked(&s, to: s.mode == .game ? s.returnMode : .game, origin: .shortcut, force: false)
        }
    }
    func updateOptions(_ options: Options, editedFrom baseline: Options? = nil, applyGame: Bool = false) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load(create: true)
            let previous = s.options
            let updated = baseline.map { previous.applyingPreferences(options, editedFrom: $0) } ?? options
            let clearedB = previous.preset(for: .presetA).isConfigured && !updated.preset(for: .presetA).isConfigured
            if clearedB && s.phase == .stable {
                if s.mode == .presetA { _ = try switchLocked(&s, to: .off, origin: .app, force: false) }
                if s.returnMode == .presetA { s.returnMode = .off }
            }
            if s.options != updated {
                if s.phase == .stable && s.mode.isPreset && s.activeOptions.preset(for: s.mode).homeEnd &&
                    (s.options.slackHomeEnd == true) != (updated.slackHomeEnd == true) {
                    let useBindings = updated.slackHomeEnd != true
                    let plan = useBindings ? try binding.plan() : nil
                    s.options = updated
                    try updateHomeEndBindings(&s, useBindings: useBindings, plan: plan)
                    s.phase = .stable; try store.save(&s)
                } else {
                    s.options = updated; try store.save(&s)
                }
            }
            if applyGame {
                let airPodsEdited = previous.airPods != updated.airPods, awdlEdited = previous.awdl != updated.awdl
                do {
                    try updateActiveGameOptions(&s, airPods: airPodsEdited, awdl: awdlEdited)
                } catch {
                    // The first operation can fail before the second one runs.
                    // Keep verified live choices so a retry sees the pending edits.
                    if s.phase == .stable {
                        var confirmed = s.options
                        if airPodsEdited { confirmed.airPods = s.activeOptions.airPods }
                        if awdlEdited { confirmed.awdl = s.activeOptions.awdl }
                        if confirmed != s.options { s.options = confirmed; try store.save(&s) }
                    }
                    throw error
                }
            }
            // Changing the login/shortcut choice never changes key mappings.
            // A mode's actual option set is recorded separately until the
            // user selects that mode again, preventing hidden changes.
            return s
        }
    }

    private func updateHomeEndBindings(_ s: inout Journal, useBindings: Bool, plan: BindingOwner?) throws {
        try backend.checkConsole()
        s.phase = useBindings ? .entering : .restoring
        if useBindings { s.binding = plan }
        try store.save(&s)
        do {
            if useBindings {
                if let plan { try binding.write(plan.after, expected: plan.before) }
            } else if let owner = s.binding {
                for note in try binding.restore(owner) { s.note(note) }
                s.binding = nil
            }
        } catch {
            s.phase = .recoveryRequired; s.error = "Home/End: \(error.localizedDescription)"
            try store.save(&s)
            throw error
        }
    }

    // Older releases used the Cocoa file whenever the live preference was
    // absent. Keep explicit opt-outs and migrate only an active line-edge setting.
    func preferLiveHomeEnd() throws {
        var changedSetting = false
        defer { if changedSetting { changed() } }
        try store.withLock {
            var state = try store.load(create: true)
            guard state.phase == .stable, state.mode.isPreset,
                  state.activeOptions.preset(for: state.mode).homeEnd,
                  state.options.slackHomeEnd == nil else { return }
            state.options.slackHomeEnd = true
            try updateHomeEndBindings(&state, useBindings: false, plan: nil)
            state.notes.removeAll { $0 == "Reopen affected editors to reload saved Home/End bindings." }
            state.phase = .stable
            try store.save(&state)
            changedSetting = true
        }
    }

    func setGameOption(airPods: Bool? = nil, awdl: Bool? = nil) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load()
            guard s.mode == .game, s.phase == .stable else { throw KLFailure("Select Game before changing its active options.") }
            if let airPods { s.options.airPods = airPods }
            if let awdl { s.options.awdl = awdl }
            try store.save(&s)
            try updateActiveGameOptions(&s, airPods: airPods != nil, awdl: awdl != nil)
            return s
        }
    }

    private func updateActiveGameOptions(_ s: inout Journal, airPods: Bool, awdl: Bool) throws {
        guard s.mode == .game, s.phase == .stable, airPods || awdl else { return }
        try backend.checkConsole()
        if awdl && s.options.awdl != s.activeOptions.awdl {
            let enabled = s.options.awdl
            guard let prior = try backend.awdl() else { throw KLFailure("AWDL state could not be read.") }
            let oldOwner = s.awdl
            let target = enabled ? false : (oldOwner?.before ?? prior)
            if prior != target {
                if enabled { s.awdl = AWDLOwner(before: prior, after: target); try store.save(&s) }
                do {
                    try backend.setAWDL(target, authorized: true)
                    guard try backend.awdl() == target else { throw KLFailure("AWDL did not report the requested state.") }
                } catch {
                    if (try? backend.awdl()) == prior {
                        s.awdl = oldOwner
                        s.options.awdl = s.activeOptions.awdl
                    } else { s.phase = .recoveryRequired; s.error = "AWDL: \(error.localizedDescription)" }
                    try store.save(&s)
                    throw error
                }
            }
            if !enabled { s.awdl = nil }
            s.activeOptions.awdl = enabled
            try store.save(&s)
        }
        if airPods && s.options.airPods != s.activeOptions.airPods {
            let enabled = s.options.airPods
            if enabled {
                let token = UUID().uuidString
                s.audio = AudioOwner(token: token); try store.save(&s)
                do { try backend.startAudio(token) }
                catch {
                    // Invalidate the token before waiting for any partial start to exit.
                    s.options.airPods = false; s.audio = nil; try store.save(&s)
                    try backend.stopAudio(token)
                    throw error
                }
            } else if let owner = s.audio {
                s.phase = .restoring; try store.save(&s)
                do { try backend.stopAudio(owner.token) }
                catch {
                    s.phase = .recoveryRequired; s.error = "AirPods: \(error.localizedDescription)"
                    try store.save(&s)
                    throw error
                }
                s.audio = nil; s.phase = .stable
            }
            s.activeOptions.airPods = enabled
            try store.save(&s)
        }
    }
    // The main-window switch changes just the Home/End option. While Windows
    // mode is active, take/restore only the Cocoa binding ownership; do not
    // cycle the HID mappings, game preferences or other resources.
    func setHomeEnd(_ enabled: Bool, expectedMode: Mode? = nil) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load(create: true)
            guard s.phase == .stable else { throw KLFailure("Restore the current profile before changing Home/End.") }
            if let expectedMode, expectedMode != s.mode {
                throw KLFailure("The active mode changed. Check the selected slot and try Home/End again.")
            }
            let mode: Mode = s.mode == .presetA ? .presetA : .windows
            var saved = s.options.preset(for: mode)
            if mode == .presetA, !enabled, saved.homeEnd, !saved.hasKeyboardMappings {
                _ = try switchLocked(&s, to: .off, origin: .app, force: false)
                saved.homeEnd = false
                s.options.setPreset(saved, for: mode)
                try store.save(&s)
                return s
            }
            if !s.mode.isPreset || s.activeOptions.preset(for: mode).homeEnd == enabled {
                if saved.homeEnd != enabled {
                    saved.homeEnd = enabled; s.options.setPreset(saved, for: mode); try store.save(&s)
                }
                return s
            }
            if enabled && s.binding != nil { throw KLFailure("A prior Home/End recovery record remains. Restore Original first.") }
            // Validate/snapshot before committing any write or changing the
            // selected option. Invalid user files are left intact.
            let useBindings = enabled && s.options.slackHomeEnd != true
            let plan = useBindings ? try binding.plan() : nil
            saved.homeEnd = enabled; s.options.setPreset(saved, for: mode)
            try updateHomeEndBindings(&s, useBindings: useBindings, plan: plan)
            var active = s.activeOptions.preset(for: mode)
            active.homeEnd = enabled; s.activeOptions.setPreset(active, for: mode)
            if s.options.slackHomeEnd != true { s.note("Reopen affected editors to reload saved Home/End bindings.") }
            s.phase = .stable; s.error = nil
            try store.save(&s)
            return s
        }
    }
    func restoreForRemoval() throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load(create: false)
            // Block queued hotkeys and login reapplication atomically with
            // restoration. A concurrent helper cannot enter Game afterward.
            s.options.automatic = false; s.options.shortcut = false; s.options.slackHomeEnd = false
            try store.save(&s)
            return try switchLocked(&s, to: .off, origin: .app, force: false)
        }
    }

    func reviewKeyboardDefaults() throws -> KeyboardResetReview {
        try store.withLock {
            try requireOriginalForKeyboardReset()
            return try inspectKeyboardDefaults()
        }
    }

    func resetKeyboardDefaults(reviewed: KeyboardResetReview) throws -> URL {
        defer { changed() }
        return try store.withLock {
            try requireOriginalForKeyboardReset()
            let current = try inspectKeyboardDefaults()
            guard current.blockers.isEmpty else { throw KLFailure(current.blockers.joined(separator: "\n")) }
            guard current == reviewed else { throw KLFailure("Keyboard settings or remapping apps changed. Scan again before resetting.") }
            guard current.hasChanges else { throw KLFailure("The scanned keyboard settings are already at their defaults.") }

            let folder = store.paths.keyboardResetBackups
            let backup = folder.appendingPathComponent("keyboard-reset-\(UUID().uuidString).json")
            let payload = try Store.canonical(KeyboardResetBackup(version: 1, created: Date(), before: current))
            let envelope = try Store.canonical(Envelope(payload: payload, sha256: Store.digest(payload)))
            try Disk.atomic(envelope, to: backup)

            do {
                try backend.clearSavedModifierMappings(expected: current.modifiers)
                // Clearing Modifier Keys can itself clear a live map. A
                // different nonempty map still needs a fresh review.
                let live = try backend.keyboards()
                guard live.map(\.id) == current.keyboards.map(\.id) else {
                    throw KLFailure("Connected keyboards changed while resetting.")
                }
                for (reviewedKeyboard, liveKeyboard) in zip(current.keyboards, live) where !liveKeyboard.map.isEmpty {
                    try backend.writeKeyboard(id: liveKeyboard.id, expected: reviewedKeyboard.map, desired: [:])
                }
                if current.bindings.present {
                    try binding.write(.absent, expected: current.bindings, validatingDictionary: false)
                }
                let verified = try inspectKeyboardDefaults()
                guard verified.boot == current.boot, verified.keyboards.map(\.id) == current.keyboards.map(\.id),
                      !verified.hasChanges, verified.blockers.isEmpty else {
                    throw KLFailure("macOS reported new mappings or a changed keyboard after the reset. Scan again.")
                }
            } catch {
                throw KLFailure("The keyboard reset stopped. Some settings may already have changed. Your backup is at \(backup.path).\n\(error.localizedDescription)")
            }
            return backup
        }
    }

    private func requireOriginalForKeyboardReset() throws {
        try backend.checkConsole()
        guard try store.load().allowsKeyboardReset else {
            throw KLFailure("Restore Original before reviewing or resetting Mac keyboard defaults.")
        }
    }

    private func inspectKeyboardDefaults() throws -> KeyboardResetReview {
        let boot = try backend.bootID()
        let keyboards = try backend.keyboards()
        guard !keyboards.isEmpty else { throw KLFailure("Connect a keyboard so macOS can verify its live mappings.") }
        let modifiers = try backend.savedModifierMappings()
        let bindings = try binding.snapshot(validatingDictionary: false)
        var blockers = try backend.competingTools()
        if modifiers.contains(where: \.forced) {
            blockers.append("Some saved modifier mappings are managed by your administrator. Review them in System Settings.")
        }
        return KeyboardResetReview(boot: boot, keyboards: keyboards, modifiers: modifiers, bindings: bindings,
                                   blockers: blockers, keyboardHandlers: backend.keyboardEventHandlers())
    }

    private func preflight(_ target: Mode, checksModifiers: Bool = true) throws {
        try backend.checkConsole()
        if target != .off {
            let conflicts = try backend.competingTools()
            guard conflicts.isEmpty else { throw KLFailure(conflicts.joined(separator: "\n")) }
        }
        if target.isPreset, checksModifiers, try backend.modifierOverride() {
            throw KLFailure("Non-default modifier-key overrides are set in macOS System Settings. Restore those defaults through System Settings before using this profile. They were not modified.")
        }
    }
    private func switchLocked(_ s: inout Journal, to target: Mode, origin: Origin, force: Bool,
                              assignedOptions: Options? = nil) throws -> Journal {
        if s.phase != .stable && target != .off { throw KLFailure("A prior operation needs restoration. Choose Original first.") }
        if s.mode == target && s.phase == .stable && (!force || target == .off) {
            if target == .off && s.error != nil { s.error = nil; try store.save(&s) }
            return s
        }
        try preflight(target, checksModifiers: (assignedOptions ?? s.options).preset(for: target).hasModifierAssignments)
        // Do not partially switch via the hotkey when an explicitly
        // administrator-authorized setting needs another authorization.
        if origin != .app, let owned = s.awdl {
            if try backend.awdl() != owned.before { throw KLFailure("Open Keymap Like Windows to authorize restoring AWDL. The current mode was kept.") }
        }
        let previous: Mode = s.mode == .game ? s.returnMode : s.mode
        if s.mode != .off || s.ownsSettings || s.phase != .stable { try restoreAll(&s, origin: origin) }
        if target == .off { return s }
        s.mode = target; s.phase = .entering; s.returnMode = target == .game ? previous : .off
        s.notes = []; s.error = nil; s.activeOptions = assignedOptions ?? s.options
        try store.save(&s)
        let previousOptions = s.options
        do {
            switch target {
            case .windows, .presetA: try enterWindows(&s)
            case .game: try enterGame(&s, origin: origin)
            case .off: break
            }
            if let assignedOptions { s.options = assignedOptions }
            s.phase = .stable; try store.save(&s)
            return s
        } catch {
            let original = error.localizedDescription
            s.options = previousOptions
            do { try restoreAll(&s, origin: origin) }
            catch { throw KLFailure("Mode change failed: \(original)\nRecovery is incomplete: \(error.localizedDescription)") }
            s.note("Previous operation failed and owned changes were restored.")
            s.error = original; try store.save(&s)
            throw KLFailure("Mode change failed. The app restored its changes and selected Original.\n\(original)")
        }
    }

    private func enterWindows(_ s: inout Journal) throws {
        // All relevant file/device baselines are read before the first write.
        let preset = s.activeOptions.preset(for: s.mode)
        let useBindings = preset.homeEnd && s.options.slackHomeEnd != true
        let home = useBindings ? try binding.plan() : nil
        guard preset.isConfigured else { return }
        if preset.hasKeyboardMappings {
            let boot = try backend.bootID(), devices = try backend.keyboards()
            for keyboard in devices { try acquire(keyboard, boot: boot, journal: &s) }
        }
        if let home = home {
            s.binding = home; try store.save(&s)
            try binding.write(home.after, expected: home.before)
        } else if useBindings {
            s.note("Original preserves the existing Home/End bindings.")
        }
        if useBindings { s.note("Reopen affected editors to reload saved Home/End bindings.") }
    }
    private func acquire(_ keyboard: Keyboard, boot: String, journal s: inout Journal) throws {
        let identity = KeyboardIdentity(boot: boot, id: keyboard.id)
        guard !s.observed.contains(identity) else { return }
        let targets = keyboard.assignments(for: s.activeOptions.preset(for: s.mode))
        guard !targets.isEmpty else { return }
        var before: KeyMap = [:], after: KeyMap = [:], merged = keyboard.map
        var cleared: [String] = []
        for (source, destination) in targets {
            if (keyboard.map[source] ?? UInt64(source)) == destination { continue }
            before[source] = keyboard.map[source]
            if optionKeyUsages.contains(destination), UInt64(source) == destination {
                merged.removeValue(forKey: source)
                cleared.append(source)
            } else {
                after[source] = destination
                merged[source] = destination
            }
        }
        s.observed.append(identity)
        if merged != keyboard.map {
            s.keyboards.append(KeyboardOwner(identity: identity, before: before, after: after,
                                             cleared: cleared.isEmpty ? nil : cleared))
        }
        // Record the ownership before even a possibly unverified write.
        try store.save(&s)
        guard merged != keyboard.map else { return }
        do {
            try backend.writeKeyboard(id: keyboard.id, expected: keyboard.map, desired: merged)
        } catch {
            let disconnected = serviceDisappeared(keyboard.id)
            guard disconnected || error is KeyboardWriteNotAttempted else { throw error }
            s.keyboards.removeAll { $0.identity == identity }
            s.observed.removeAll { $0 == identity }
            try store.save(&s)
            if !disconnected { throw error }
        }
    }

    private func serviceDisappeared(_ id: String) -> Bool {
        guard let live = try? backend.keyboards(), !live.isEmpty else { return false }
        return !live.contains { $0.id == id }
    }

    private func prefPlan(_ domain: Domain) throws -> [PrefOwner] {
        var records: [PrefOwner] = []
        for key in domain.keys {
            for scope in HostScope.allCases {
                let address = PrefKey(domain: domain, scope: scope, key: key)
                let before = try backend.preference(address)
                // Set the universal per-user value. Replace a current-host
                // override only when one already exists, preserving absence.
                if scope == .current && before == nil { continue }
                if before != domain.wanted { records.append(PrefOwner(key: address, before: before, after: domain.wanted)) }
            }
        }
        return records
    }
    private func gamePlan(_ domain: Domain, journal s: inout Journal) -> [PrefOwner] {
        do { return try prefPlan(domain) }
        catch { s.note("\(domain.rawValue) is not accessible and was left unchanged: \(error.localizedDescription)"); return [] }
    }
    private func acquirePrefs(_ records: [PrefOwner], domain: Domain, journal s: inout Journal) throws {
        guard !records.isEmpty else { return }
        s.preferences += records; try store.save(&s)
        try backend.writePreferences(records.map { PrefUpdate(key: $0.key, expected: $0.before, value: $0.after) })
        try backend.refresh(domain)
    }
    private func enterGame(_ s: inout Journal, origin: Origin) throws {
        let magnet: String?
        do { magnet = try backend.magnet() } catch { magnet = nil; s.note("Magnet was left unchanged: \(error.localizedDescription)") }
        let dock = gamePlan(.dock, journal: &s), airDrop = gamePlan(.airDrop, journal: &s)
        let linear: Int?
        do { linear = try backend.linear() } catch { linear = nil; s.note("Live mouse acceleration could not be read.") }
        let mousePrefs = linear != nil ? gamePlan(.global, journal: &s) : []
        s.gameBoot = try? backend.bootID()
        if let keyboard = try? backend.keyboards(), keyboard.contains(where: \.hasKnownWindowsModifiers) {
            s.note("A Windows-style keyboard map existed outside this app. It was preserved; restore the earlier mapper for native keyboard behavior in Game.")
        }

        if s.activeOptions.awdl {
            if origin != .app {
                s.activeOptions.awdl = false
                s.note("Optional AWDL requires the app's administrator dialogue and was not changed by the shortcut.")
            }
            else if let value = try backend.awdl() {
                if value {
                    s.awdl = AWDLOwner(before: true, after: false); try store.save(&s)
                    do { try backend.setAWDL(false, authorized: true) }
                    catch {
                        // A cancelled/denied optional operation with the
                        // baseline verified unchanged is not a partial write.
                        if (try? backend.awdl()) == true {
                            s.awdl = nil; s.activeOptions.awdl = false
                            s.note("AWDL was not changed: \(error.localizedDescription)"); try store.save(&s)
                        } else { throw error }
                    }
                } else { s.note("AWDL was already down and will not be claimed.") }
            } else {
                s.activeOptions.awdl = false
                s.note("AWDL is unavailable and was not changed.")
            }
        }
        if let magnet = magnet {
            s.magnet = MagnetOwner(path: magnet); try store.save(&s); try backend.quitMagnet()
        }
        try acquirePrefs(airDrop, domain: .airDrop, journal: &s)
        if let linear = linear {
            if linear != 1 || !mousePrefs.isEmpty {
                // Writing the persistent preference may itself affect the
                // live IOHID value. Journal both before that can happen.
                s.mouse = MouseOwner(before: linear, after: 1); try store.save(&s)
            }
            try acquirePrefs(mousePrefs, domain: .global, journal: &s)
            if try backend.linear() != 1 { try backend.setLinear(1) }
        } else { s.note("Mouse-only acceleration is unavailable on this macOS session; mouse preferences were not changed.") }
        try acquirePrefs(dock, domain: .dock, journal: &s)
        if s.activeOptions.airPods {
            let token = UUID().uuidString
            s.audio = AudioOwner(token: token); try store.save(&s)
            do { try backend.startAudio(token) }
            catch {
                s.note("Optional silent AirPods playback is unavailable: \(error.localizedDescription)")
                s.activeOptions.airPods = false; s.audio = nil; try store.save(&s)
            }
        }
    }

    private func restoreKeyboards(_ s: inout Journal) throws {
        if s.keyboards.isEmpty { s.observed = []; return }
        let boot = try backend.bootID()
        for owner in Array(s.keyboards.reversed()) {
            if owner.identity.boot == boot {
                let devices = try backend.keyboards()
                // With zero visible keyboard services we cannot distinguish
                // disconnection from a denied/restricted read in this boot.
                guard !devices.isEmpty else { throw KLFailure("Keyboard service state is unavailable; its original mapping was retained in the journal.") }
                if let live = devices.first(where: { $0.id == owner.identity.id }) {
                    var restored = live.map
                    for key in owner.sources {
                        if live.map[key] == owner.after[key] { restored[key] = owner.before[key] }
                        else if live.map[key] != owner.before[key] { s.note("An independently changed modifier mapping was preserved.") }
                    }
                    if restored != live.map {
                        do { try backend.writeKeyboard(id: live.id, expected: live.map, desired: restored) }
                        catch { if !serviceDisappeared(live.id) { throw error } }
                    }
                }
                // A verified service list no longer contains this registry
                // ID: the volatile former service no longer owns a map.
            }
            s.keyboards.removeAll { $0.identity == owner.identity }
            s.observed.removeAll { $0 == owner.identity }; try store.save(&s)
        }
        s.observed = []
    }

    private func restorePrefs(_ domain: Domain, journal s: inout Journal) throws {
        let owners = s.preferences.filter { $0.key.domain == domain }
        guard !owners.isEmpty else { return }
        var changes: [PrefUpdate] = [], needsRefresh = false
        for owner in owners {
            let live = try backend.preference(owner.key)
            if live == owner.after {
                changes.append(PrefUpdate(key: owner.key, expected: live, value: owner.before)); needsRefresh = true
            } else if live == owner.before { needsRefresh = true }
            else { s.note("Independently edited \(owner.key.key) was preserved.") }
        }
        try backend.writePreferences(changes)
        // If a previous restore wrote the original value but stopped before
        // the service refreshed, this retry still refreshes that service.
        if needsRefresh { try backend.refresh(domain) }
        s.preferences.removeAll { $0.key.domain == domain }; try store.save(&s)
    }

    private func restoreAll(_ s: inout Journal, origin: Origin) throws {
        try backend.checkConsole()
        if let awdl = s.awdl, origin != .app, try backend.awdl() != awdl.before {
            throw KLFailure("Open the app for administrator-authorized AWDL restoration. Other settings were left alone.")
        }
        try store.archive(s)
        s.phase = .restoring; try store.save(&s)
        var faults: [String] = []
        // AWDL is restored first, so a rejected authorization can be retried
        // without unnecessarily restoring other mode resources.
        if let awdl = s.awdl {
            do {
                guard let live = try backend.awdl() else { throw KLFailure("AWDL is not currently visible.") }
                if live == awdl.after { try backend.setAWDL(awdl.before, authorized: origin == .app) }
                s.awdl = nil; try store.save(&s)
            } catch {
                s.phase = .recoveryRequired; s.error = "AWDL: \(error.localizedDescription)"; try store.save(&s)
                throw KLFailure("AWDL restoration needs your attention. \(error.localizedDescription)")
            }
        }
        if let audio = s.audio {
            do { try backend.stopAudio(audio.token); s.audio = nil; try store.save(&s) }
            catch { faults.append("Audio: \(error.localizedDescription)") }
        }
        // Preserve independently changed live mouse settings even if restoring
        // the global preference would otherwise move the live value.
        if var owner = s.mouse, owner.restoreTarget == nil {
            do {
                guard let prior = try backend.linear() else { throw KLFailure("Original live mouse setting cannot be verified.") }
                owner.restoreTarget = prior == owner.after ? owner.before : prior
                if prior != owner.after && prior != owner.before { s.note("An independent live mouse change was preserved.") }
                s.mouse = owner; try store.save(&s)
            } catch { faults.append("Mouse baseline: \(error.localizedDescription)") }
        }
        for domain in Domain.allCases {
            // Restoring a global preference can change the live value. Do
            // not do so until the prior live value has been journaled.
            if domain == .global && s.mouse != nil && s.mouse?.restoreTarget == nil { continue }
            do { try restorePrefs(domain, journal: &s) }
            catch { faults.append("\(domain.rawValue): \(error.localizedDescription)") }
        }
        if let owner = s.mouse {
            do {
                guard let target = owner.restoreTarget, let current = try backend.linear() else { throw KLFailure("Original live mouse setting cannot be verified.") }
                guard !s.preferences.contains(where: { $0.key.domain == .global }) else { throw KLFailure("Restore the persistent mouse preference first.") }
                if current != target { try backend.setLinear(target) }
                s.mouse = nil; try store.save(&s)
            } catch { faults.append("Mouse: \(error.localizedDescription)") }
        }
        if let magnet = s.magnet {
            do { if try backend.magnet() == nil { try backend.launchMagnet(magnet.path) }; s.magnet = nil; try store.save(&s) }
            catch { faults.append("Magnet: \(error.localizedDescription)") }
        }
        if let home = s.binding {
            do { for note in try binding.restore(home) { s.note(note) }; s.binding = nil; try store.save(&s) }
            catch { faults.append("Home/End: \(error.localizedDescription)") }
        }
        do { try restoreKeyboards(&s) } catch { faults.append("Keyboard: \(error.localizedDescription)") }
        if !faults.isEmpty {
            s.phase = .recoveryRequired; s.error = faults.joined(separator: "\n"); try store.save(&s)
            throw KLFailure("Restoration incomplete. Choose Original to retry using the saved recovery data.\n\(s.error ?? "")")
        }
        s.mode = .off; s.phase = .stable; s.returnMode = .off; s.observed = []; s.activeOptions = Options(homeEnd: false); s.gameBoot = nil; s.error = nil
        try store.save(&s)
    }

    // Login startup is optional. During the desktop session an active preset
    // also applies to newly visible keyboard services.
    func resume(origin event: Origin) throws -> Journal {
        defer { changed() }
        return try store.withLock {
            var s = try store.load()
            // Fast user switching can hide a connection event from the inactive
            // desktop. Reconcile the active preset upon returning to the session.
            let origin: Origin = event == .sessionActivation ? (s.options.automatic ? .login : .device) : event
            guard origin == .device ? s.wantsKeyboardReconnect : s.options.automatic else { return s }
            if s.phase != .stable {
                guard origin == .login else { return s }
                return try switchLocked(&s, to: .off, origin: .login, force: false)
            }
            switch s.mode {
            case .off: return s
            case .windows, .presetA:
                do { try refreshWindows(&s) }
                catch { s.error = error.localizedDescription; try store.save(&s); throw error }
            case .game:
                // Game selection survives reboot, unlike the original tool.
                // Only known volatile resources are reacquired; never prompt
                // for AWDL or overwrite independently edited preferences.
                if origin == .login { try refreshGame(&s) }
            }
            return s
        }
    }
    private func refreshWindows(_ s: inout Journal) throws {
        let preset = s.activeOptions.preset(for: s.mode)
        guard preset.hasKeyboardMappings else { return }
        try backend.checkConsole()
        let boot = try backend.bootID(), devices = try backend.keyboards()
        // The last keyboard may have been unplugged. Keep the prior evidence
        // until a nonempty service list can confirm which identities are gone.
        guard !devices.isEmpty else { return }
        let identities = Set(devices.map { KeyboardIdentity(boot: boot, id: $0.id) })
        let old = s
        // Lost or previous-boot services have lost their volatile mapping;
        // never apply their old baselines to a newly created service.
        s.observed = s.observed.filter { identities.contains($0) }
        s.keyboards = s.keyboards.filter { identities.contains($0.identity) }
        let observed = Set(s.observed)
        let new = devices.filter {
            !observed.contains(KeyboardIdentity(boot: boot, id: $0.id)) && !$0.assignments(for: preset).isEmpty
        }
        if !new.isEmpty {
            try preflight(s.mode, checksModifiers: preset.hasModifierAssignments)
            s.phase = .entering; try store.save(&s)
            var skipped: KeyboardWriteNotAttempted?
            for keyboard in new {
                do { try acquire(keyboard, boot: boot, journal: &s) }
                catch let error as KeyboardWriteNotAttempted { skipped = error }
                catch { s.phase = .recoveryRequired; throw error }
            }
            s.phase = .stable
            if let skipped { throw skipped }
        }
        let drift = devices.contains { observed.contains(KeyboardIdentity(boot: boot, id: $0.id)) && !$0.matches(preset) }
        let driftNote = "A connected keyboard's mapping differs from this preset. Select it again to apply it."
        if drift { s.note(driftNote) }
        else { s.notes.removeAll { $0 == driftNote } }
        if s.options.slackHomeEnd != true, preset.homeEnd, (try? binding.matches()) != true { s.note("Home/End bindings changed outside the app. Select the preset again to reapply them.") }
        s.error = nil
        if s != old { try store.save(&s) }
    }
    private func refreshGame(_ s: inout Journal) throws {
        try preflight(.game)
        let boot = try? backend.bootID(), old = s
        if let boot = boot, boot != s.gameBoot {
            // The recorded preference may have been edited by the user. In
            // that case do not enforce the related live setting at login.
            let effective = try? effectivePreference(.global, key: Domain.global.keys[0])
            if effective == Domain.global.wanted, let live = try backend.linear(), live != 1 {
                if s.mouse == nil { s.mouse = MouseOwner(before: live, after: 1); try store.save(&s) }
                do { try backend.setLinear(1) } catch { s.note("Game mouse reapplication needs attention: \(error.localizedDescription)") }
            }
            if let path = try backend.magnet() {
                if s.magnet == nil || s.magnet?.path != path { s.magnet = MagnetOwner(path: path); try store.save(&s) }
                do { try backend.quitMagnet() } catch { s.note("Magnet started again at login: \(error.localizedDescription)") }
            }
            s.gameBoot = boot
        }
        if let audio = s.audio, s.activeOptions.airPods {
            do { try backend.startAudio(audio.token) } catch { s.note("Optional AirPods playback needs attention: \(error.localizedDescription)") }
        }
        if s.activeOptions.awdl, (try? backend.awdl()) == true { s.note("AWDL has reactivated. It is never disabled automatically; select Game in the app to authorize it again if required.") }
        if s != old { try store.save(&s) }
    }

    private func effectivePreference(_ domain: Domain, key: String) throws -> PrefValue? {
        if let current = try backend.preference(PrefKey(domain: domain, scope: .current, key: key)) { return current }
        return try backend.preference(PrefKey(domain: domain, scope: .any, key: key))
    }

    func inspect(create: Bool = false) throws -> Snapshot {
        try store.withLock {
            let s = try store.load(create: create)
            var features: [Feature] = [], alerts = s.notes
            var keyboardReadback: KeyboardReadback?
            var devices: [Keyboard] = []
            let preset = s.activeOptions.preset(for: s.mode)
            func feature(_ name: String, _ detail: String, _ level: Feature.Level) { features.append(Feature(name: name, detail: detail, level: level)) }
            if let error = s.error { alerts.insert(error, at: 0) }
            if s.phase != .stable { alerts.insert("A mode change was interrupted or could not be verified. Choose Original to restore the app's changes.", at: 0) }
            do {
                let live = try backend.keyboards()
                devices = live
                let assigned = live.filter { !$0.assignments(for: preset).isEmpty }
                if s.mode.isPreset && preset.hasKeyboardMappings {
                    let matching = assigned.filter { $0.matches(preset) }.count
                    let readback = KeyboardReadback(matching: matching, total: assigned.count)
                    keyboardReadback = readback
                    if assigned.isEmpty && !live.isEmpty {
                        feature("Keyboard mappings", "Waiting for a keyboard with saved overrides", .inactive)
                    } else {
                        feature("Modifier keys", "\(matching) of \(assigned.count) assigned keyboard services match", readback.allMatch ? .ok : .attention)
                    }
                } else if live.contains(where: \.hasKnownWindowsModifiers) {
                    feature("Modifier keys", "Pre-existing Windows mapping still present", .attention)
                } else { feature("Modifier keys", "No app-owned Windows profile selected", s.keyboards.isEmpty ? .inactive : .attention) }
                if live.isEmpty { alerts.append("No keyboard service was visible for physical verification.") }
            } catch { feature("Modifier keys", "Readback unavailable", .attention) }
            if s.mode.isPreset && preset.homeEnd && s.options.slackHomeEnd == true {
                feature("Home / End", "Live in editable text with keyboard helper", .inactive)
            } else if s.mode.isPreset && preset.homeEnd {
                let matched = (try? binding.matches()) == true
                feature("Home / End", matched ? "AppKit bindings saved" : "AppKit bindings changed or unreadable", matched ? .inactive : .attention)
            } else { feature("Home / End", "Not managed in this mode", .inactive) }
            if s.mode == .game {
                if let live = try? backend.linear() { feature("Mouse acceleration", live == 1 ? "Linear / acceleration off" : "Not linear", live == 1 ? .ok : .attention) }
                else { feature("Mouse acceleration", "Unavailable · not assumed", .attention) }
                let dock = try? Domain.dock.keys.allSatisfy { try effectivePreference(.dock, key: $0) == Domain.dock.wanted }
                feature("Hot corners", dock == true ? "Disabled in preferences" : "Changed / unavailable", dock == true ? .ok : .attention)
                let air = (try? effectivePreference(.airDrop, key: Domain.airDrop.keys[0])) == Domain.airDrop.wanted
                feature("AirDrop receiving", air ? "Off in preferences" : "Changed / unavailable", air ? .ok : .attention)
                do { let running = try backend.magnet() != nil; feature("Magnet", running ? "Running" : "Not running", running ? .attention : .ok) }
                catch { feature("Magnet", "Unavailable", .attention) }
                if s.activeOptions.awdl {
                    let status = try? backend.awdl()
                    feature("AWDL", status == false ? "Interface down (live flags)" : "Up / unavailable", status == false ? .ok : .attention)
                } else { feature("AWDL", "Untouched · optional", .inactive) }
                if s.activeOptions.airPods {
                    let audio = backend.audioStatus(), running = audio?.token == s.audioToken && audio?.running == true
                    feature("AirPods hold", running ? (audio?.state == "active" ? "Playing silent output" : "Waiting for eligible output") : "Not running", running ? .ok : .attention)
                } else { feature("AirPods hold", "Disabled · optional", .inactive) }
            }
            if s.mode.isPreset && preset != s.options.preset(for: s.mode) || s.mode == .game && (s.activeOptions.awdl != s.options.awdl || s.activeOptions.airPods != s.options.airPods) {
                alerts.append("Options were saved. Select the current mode again to apply its updated options.")
            }
            return Snapshot(journal: s, features: features, alerts: alerts, keyboardReadback: keyboardReadback, devices: devices)
        }
    }
}
