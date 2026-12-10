// All tests below use an in-memory fake backend and isolated temporary files.
// No test installs a login item, modifies the real HID map, or requests sudo.
import Foundation
import AppKit
import Carbon
import CoreGraphics
import Darwin

final class FakeBackend: Backend {
    var boot = "boot-A"
    var devices: [String: Keyboard] = [
        "101": Keyboard(id: "101", name: "Built-in keyboard", map: [String(0x7000000E0): 0x7000000E2, String(0x700000039): 0x700000029], builtIn: true),
        "102": Keyboard(id: "102", name: "Built-in keyboard service", map: [String(0x700000039): 0x7000000E0], builtIn: true)
    ]
    var prefs: [PrefKey: PrefValue] = [:]
    var mouse: Int? = 0
    var running: String? = "/Applications/Magnet.app"
    var awdlValue: Bool? = true
    var audio: AudioStatus?
    var conflicts: [String] = []
    var override = false
    var savedModifiers: [SavedModifierMapping] = []
    var eventHandlers: [String]? = []
    var console = true
    var keyboardReadDenied = false
    var beforeKeyboardWrite: ((String) -> Void)?
    var failAfter: String?
    var hideAfterKeyboardWrite = false
    var cancelAWDL = false
    var prefChangesMouse = false
    var calls: [String] = []
    init() {
        for key in Domain.dock.keys { prefs[PrefKey(domain: .dock, scope: .any, key: key)] = .integer(5) }
        prefs[PrefKey(domain: .dock, scope: .current, key: Domain.dock.keys[0])] = .integer(12)
        prefs[PrefKey(domain: .airDrop, scope: .any, key: "DiscoverableMode")] = .text("Contacts Only")
        prefs[PrefKey(domain: .global, scope: .current, key: "com.apple.mouse.linear")] = .boolean(false)
    }
    func action(_ name: String) throws {
        calls.append(name)
        if failAfter == name { failAfter = nil; throw KLFailure("Injected failure after \(name)") }
    }
    func checkConsole() throws { if !console { throw KLFailure("inactive user") } }
    func competingTools() throws -> [String] { conflicts }
    func modifierOverride() throws -> Bool { override }
    func savedModifierMappings() throws -> [SavedModifierMapping] { savedModifiers }
    func clearSavedModifierMappings(expected: [SavedModifierMapping]) throws {
        guard expected == savedModifiers else { throw KLFailure("Saved modifier mappings changed") }
        if expected.isEmpty { return }
        savedModifiers = []
        try action("clear-saved-modifiers")
    }
    func keyboardEventHandlers() -> [String]? { eventHandlers }
    func bootID() throws -> String { boot }
    func keyboards() throws -> [Keyboard] {
        if keyboardReadDenied { throw KLFailure("injected unreadable keyboards") }
        return devices.values.sorted { $0.id < $1.id }
    }
    func writeKeyboard(id: String, expected: KeyMap, desired: KeyMap) throws {
        let before = beforeKeyboardWrite
        beforeKeyboardWrite = nil
        before?(id)
        guard devices[id]?.map == expected else { throw KeyboardWriteNotAttempted(reason: "conflicting map") }
        devices[id]?.map = desired
        if hideAfterKeyboardWrite { hideAfterKeyboardWrite = false; keyboardReadDenied = true; throw KLFailure("unverified HID write") }
        try action("keyboard-\(id)")
    }
    func preference(_ key: PrefKey) throws -> PrefValue? { prefs[key] }
    func writePreferences(_ updates: [PrefUpdate]) throws {
        for update in updates { guard prefs[update.key] == update.expected else { throw KLFailure("conflict") } }
        for update in updates { prefs[update.key] = update.value }
        if let domain = updates.first?.key.domain {
            if prefChangesMouse && domain == .global {
                let value = prefs[PrefKey(domain: .global, scope: .current, key: "com.apple.mouse.linear")] ?? prefs[PrefKey(domain: .global, scope: .any, key: "com.apple.mouse.linear")]
                mouse = value == .boolean(true) ? 1 : 0
            }
            try action(domain.rawValue)
        }
    }
    func refresh(_ domain: Domain) throws { try action("refresh-\(domain.rawValue)") }
    func linear() throws -> Int? { mouse }
    func setLinear(_ value: Int) throws { mouse = value; try action("linear") }
    func magnet() throws -> String? { running }
    func quitMagnet() throws { running = nil; try action("magnet") }
    func launchMagnet(_ path: String) throws { running = path; try action("magnet-restore") }
    func awdl() throws -> Bool? { awdlValue }
    func setAWDL(_ up: Bool, authorized: Bool) throws {
        guard authorized else { throw KLFailure("admin permission required") }
        if cancelAWDL { cancelAWDL = false; throw KLFailure("user cancelled") }
        awdlValue = up; try action("awdl")
    }
    func audioStatus() -> AudioStatus? { audio }
    func startAudio(_ token: String) throws {
        audio = AudioStatus(token: token, running: true, state: "waiting"); try action("audio")
    }
    func stopAudio(_ token: String) throws { audio?.running = false; try action("audio-stop") }
}

final class Fixture {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("KLW-test-\(UUID().uuidString)", isDirectory: true)
    let backend = FakeBackend()
    var paths: Paths!
    var controller: Controller!
    var originalDevices: [String: Keyboard]!
    var originalPrefs: [PrefKey: PrefValue]!
    var originalBinding: BindingSnapshot!
    init() throws {
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        paths = Paths(root: temp.appendingPathComponent("state"), bindings: temp.appendingPathComponent("KeyBindings/DefaultKeyBinding.dict"), legacyRoot: nil, legacyLoL: nil)
        originalDevices = backend.devices; originalPrefs = backend.prefs
        // OpenStep, non-default file mode; exact restoration is tested.
        let raw = Data("{ custom = \"keep:\"; \"\\UF729\" = \"scrollToBeginningOfDocument:\"; }\n".utf8)
        originalBinding = BindingSnapshot(data: raw, mode: 0o640)
        try Disk.atomic(raw, to: paths.bindings, mode: 0o640)
        controller = Controller(paths: paths, backend: backend, notify: false)
        _ = try controller.state(create: true)
    }
    deinit { if temp.lastPathComponent.hasPrefix("KLW-test-") { try? FileManager.default.removeItem(at: temp) } }
    @discardableResult func options(_ change: (inout Options) -> Void) throws -> Options {
        var options = try controller.state().options; change(&options); _ = try controller.updateOptions(options); return options
    }
    func original() throws {
        try expect(backend.devices == originalDevices, "keyboard baselines")
        try expect(backend.prefs == originalPrefs, "preference baselines")
        try expect(try controller.binding.snapshot() == originalBinding, "exact binding bytes/mode")
        try expect(backend.mouse == 0, "mouse baseline")
        try expect(backend.running == "/Applications/Magnet.app", "Magnet baseline")
        try expect(backend.awdlValue == true, "AWDL baseline")
        let state = try controller.state()
        try expect(state.mode == .off && state.phase == .stable && !state.ownsSettings, "stable Off / no ownership")
    }
    func mapped() throws {
        let order = try controller.state().activeOptions.keyboardOrder
        for keyboard in backend.devices.values {
            try expect(keyboard.matchesWindowsModifiers(externalOrder: order), "the modifier map matches each keyboard order")
        }
    }
}

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw KLFailure("Assertion: \(message)") }
}
func fails(_ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw KLFailure("Expected a failure; operation succeeded")
}

let cases: [(String, (Fixture) throws -> Void)] = [
    ("Slot A opens with GL and Slot B starts empty", { f in
        let initial = try f.controller.state(create: true).options
        try expect(initial.preset(for: .windows).layout == .automatic(.pc), "default GL layout in A")
        try expect(!initial.preset(for: .presetA).isConfigured, "B has no layout or overrides")
        let pcKeys: [PresetKey] = [.control, .command, .option]
        try expect(pcKeys.map { ExternalKeyboardOrder.pc.glOutput(for: $0) } == [.command, .option, .control],
                   "GL diagram shows the left PC cycle")
        try expect(pcKeys.map { ExternalKeyboardOrder.pc.glOutput(for: $0, right: true) } == [.command, .control, .option],
                   "GL diagram shows the right PC swap")
        let macKeys: [PresetKey] = [.control, .option, .command]
        try expect(macKeys.map { ExternalKeyboardOrder.mac.glOutput(for: $0) } == [.command, .option, .control],
                   "GL diagram shows the Mac swap in Mac key order")
        let blank = try f.controller.select(.presetA)
        try expect(blank.mode == .presetA && !blank.ownsSettings && f.backend.calls.isEmpty, "blank preset owns nothing")
        try f.options { $0.shortcut = true }
        _ = try f.controller.toggleFromShortcut()
        try expect(try f.controller.state().returnMode == .presetA, "Game returns to B")
        _ = try f.controller.toggleFromShortcut()
        try expect(try f.controller.state().mode == .presetA, "shortcut restored B")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Both slots can assign and apply all six layouts to both sides", { f in
        let cases: [(ModifierPermutation, [PresetKey], GameShortcutChord)] = [
            (.identity, [.control, .option, .command], .controlOption),
            (.swapControlOption, [.option, .control, .command], .controlOption),
            (.swapControlCommand, [.command, .option, .control], .commandOption),
            (.swapOptionCommand, [.control, .command, .option], .commandControl),
            (.forwardCycle, [.option, .command, .control], .commandOption),
            (.reverseCycle, [.command, .control, .option], .commandControl)
        ]
        let inputs: [PresetKey] = [.control, .option, .command]
        try expect(Set(cases.map { $0.1 }).count == 6 && cases.count == ModifierPermutation.allCases.count, "every permutation is covered")
        f.backend.devices["101"]?.builtIn = false
        let baseline = f.backend.devices
        for slot: Mode in [.windows, .presetA] {
            for (permutation, outputs, shortcut) in cases {
                try expect(inputs.map { permutation.output(for: $0) } == outputs, "keycap diagrams show the actual outputs")
                let selected = try f.controller.assignLayout(.permutation(permutation), to: slot)
                try expect(selected.mode == slot && selected.activeOptions.preset(for: slot).modifierPermutation == permutation,
                           "edited slot is immediately applied")
                try expect(try f.controller.state().options.preset(for: slot).modifierPermutation == permutation, "choice survives reload")
                let keyboards = try f.backend.keyboards()
                for keyboard in keyboards {
                    for (input, output) in zip(inputs, outputs) {
                        for (source, destination) in zip(input.usages, output.usages) {
                            try expect((keyboard.map[String(source)] ?? source) == destination, "expected logical key on each side")
                        }
                    }
                }
                try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "readback confirms the applied preset")
                try expect(GameShortcutChord.detect(in: keyboards, preset: selected.activeOptions.preset(for: slot)) == shortcut, "chord follows the assigned outputs")
            }
        }
        _ = try f.controller.select(.off)
        try expect(f.backend.devices == baseline, "independent mappings return when leaving the slots")
    }),
    ("Slot assignments keep independent options and clearing B removes its Game return target", { f in
        try f.options { $0.externalKeyboardOrder = .mac; $0.shortcut = true }
        let a = try f.controller.assignLayout(.permutation(.forwardCycle), to: .windows)
        try expect(a.options.keyboardOrder == .mac && a.options.homeEnd, "custom A keeps GL preferences and Home/End")
        let b = try f.controller.assignLayout(.permutation(.swapControlOption), to: .presetA)
        try expect(b.options.preset(for: .windows).layout == .permutation(.forwardCycle), "B does not edit A")
        try expect(!b.options.preset(for: .presetA).homeEnd, "B keeps its own Home/End")
        _ = try f.controller.toggleFromShortcut()
        let cleared = try f.controller.assignLayout(.unassigned, to: .presetA)
        try expect(cleared.mode == .game && cleared.returnMode == .off, "clear leaves Game active and drops the empty return target")
        try expect(!cleared.options.preset(for: .presetA).isConfigured, "B is empty again")
        _ = try f.controller.toggleFromShortcut()
        let gl = try f.controller.assignLayout(.automatic(.mac), to: .windows)
        try expect(gl.options.preset(for: .windows).layout == .automatic(.mac), "GL can be reapplied to A")
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "GL verified")
    }),
    ("A failed slot assignment preserves the prior saved layout", { f in
        _ = try f.controller.assignLayout(.permutation(.identity), to: .presetA)
        _ = try f.controller.select(.off)
        f.backend.failAfter = "keyboard-101"
        try fails { _ = try f.controller.assignLayout(.permutation(.reverseCycle), to: .presetA) }
        let state = try f.controller.state()
        try expect(state.options.preset(for: .presetA).layout == .permutation(.identity), "failed choice was not saved")
        try expect(state.mode == .off && state.phase == .stable, "failed HID write was restored")
        try f.original()
    }),
    ("Preferences merge only edited controls and individual model keys into the current slots", { f in
        let id = "2131:326"
        let initial = try f.options {
            $0.presetA = KeyboardPreset(overrides: [id: KeyboardOverride(name: "PC", keys: [.command: .control])])
        }
        var draft = initial
        draft.automatic = true
        draft.presetA?.overrides[id]?.keys[.command] = nil
        draft.presetA?.overrides[id]?.externalOrder = .mac
        _ = try f.controller.assignLayout(.permutation(.forwardCycle), to: .presetA)
        _ = try f.controller.setHomeEnd(true)
        try f.options {
            $0.shortcut = true
            $0.presetA?.overrides[id]?.keys[.end] = .home
        }
        let saved = try f.controller.updateOptions(draft, editedFrom: initial)
        let b = saved.options.preset(for: .presetA)
        try expect(b.layout == .permutation(.forwardCycle) && b.homeEnd, "saved layout and later Home/End toggle survive")
        try expect(b.overrides[id]?.keys == [.end: .home] && b.overrides[id]?.externalOrder == .mac,
                   "removing one key preserves another key edited on the same model and saves its order")
        try expect(saved.options.automatic && saved.options.shortcut, "independent helper changes survive")
    }),
    ("the external-order preference updates adaptive GL in either slot on reapplication", { f in
        let selected = try f.controller.assignLayout(.automatic(.pc), to: .presetA)
        var draft = selected.options
        draft.externalKeyboardOrder = .mac
        let saved = try f.controller.updateOptions(draft, editedFrom: selected.options)
        try expect(saved.activeOptions.preset(for: .presetA).order == .pc, "live B waits for reselection")
        for slot in [Mode.windows, .presetA] {
            try expect(saved.options.preset(for: slot).layout == .automatic(.mac), "saved GL order follows the shared preference")
        }
        let reapplied = try f.controller.select(.presetA)
        try expect(reapplied.activeOptions.preset(for: .presetA).order == .mac, "reselected B uses the saved order")
    }),
    ("a Home/End edit queued from another slot cannot change the newly selected preset", { f in
        let b = try f.controller.assignLayout(.permutation(.identity), to: .presetA)
        let a = try f.controller.select(.windows)
        try fails { _ = try f.controller.setHomeEnd(false, expectedMode: b.mode) }
        try expect(try f.controller.state() == a && f.controller.binding.matches(),
                   "stale B switch preserved A's settings, mode and active Home/End bindings")
    }),
    ("clearing the final slot-B option restores Original and clears an empty Game return target", { f in
        try f.options { $0.presetA = KeyboardPreset(homeEnd: true); $0.shortcut = true }
        f.backend.override = true
        _ = try f.controller.select(.presetA)
        try expect(try f.controller.binding.matches(), "Home/End-only slot can coexist with saved modifier settings")
        let cleared = try f.controller.setHomeEnd(false)
        try expect(cleared.mode == .off && !cleared.options.preset(for: .presetA).isConfigured, "empty slot is released")
        try f.original()
        try f.options { $0.presetA = KeyboardPreset(homeEnd: true) }
        _ = try f.controller.select(.presetA)
        let game = try f.controller.toggleFromShortcut()
        var draft = game.options
        draft.presetA?.homeEnd = false
        let updated = try f.controller.updateOptions(draft, editedFrom: game.options)
        try expect(updated.mode == .game && updated.returnMode == .off, "removing the last behavior while in Game resets its return target")
        _ = try f.controller.toggleFromShortcut()
        try f.original()
    }),
    ("saving an unrelated setting in Game does not enable a pending privileged option", { f in
        try f.options { $0.shortcut = true; $0.awdl = true }
        let game = try f.controller.toggleFromShortcut()
        let calls = f.backend.calls
        try expect(game.options.awdl && !game.activeOptions.awdl, "shortcut defers privileged AWDL")
        var draft = game.options
        draft.externalKeyboardOrder = .mac
        let saved = try f.controller.updateOptions(draft, editedFrom: game.options, applyGame: true)
        try expect(saved.mode == .game && !saved.activeOptions.awdl && f.backend.calls == calls,
                   "editing the preset order leaves the privileged Game option pending")
    }),
    ("a partial Game preferences save keeps confirmed choices and retries outstanding edits", { f in
        let game = try f.controller.select(.game)
        var draft = game.options
        draft.automatic = true; draft.awdl = true; draft.airPods = true
        f.backend.cancelAWDL = true
        try fails { _ = try f.controller.updateOptions(draft, editedFrom: game.options, applyGame: true) }
        let stored = try f.controller.state().options
        try expect(stored.automatic && !stored.airPods && !stored.awdl, "only the confirmed login option was committed")
        var retry = stored.applyingPreferences(draft, editedFrom: game.options)
        retry.automatic = false
        f.backend.cancelAWDL = false
        let applied = try f.controller.updateOptions(retry, editedFrom: stored, applyGame: true)
        try expect(!applied.options.automatic && applied.activeOptions.awdl && applied.activeOptions.airPods,
                   "revised preferences and both pending Game options are applied")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Preset-A permutations survive reconnect and layer overrides last", { f in
        try f.options {
            $0.automatic = true
            $0.presetA = KeyboardPreset(overrides: ["2131:326": KeyboardOverride(name: "Realforce", keys: [.control: .control])],
                                        modifierPermutation: .reverseCycle)
        }
        _ = try f.controller.select(.presetA)
        let modelKeyboard = Keyboard(id: "204", name: "Realforce", map: [:], builtIn: false, modelID: "2131:326")
        let otherKeyboard = Keyboard(id: "205", name: "Other keyboard", map: [:], builtIn: false)
        f.backend.devices[modelKeyboard.id] = modelKeyboard
        f.backend.devices[otherKeyboard.id] = otherKeyboard
        _ = try f.controller.resume(origin: .device)
        let control = PresetKey.control.usages[0], option = PresetKey.option.usages[0]
        try expect((f.backend.devices["204"]?.map[String(control)] ?? control) == control, "model override wins")
        try expect(f.backend.devices["204"]?.map[String(option)] == control, "unmodified key still uses the permutation")
        try expect(f.backend.devices["205"]?.map[String(control)] == PresetKey.command.usages[0], "new general keyboard gets the permutation")
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "both new devices are verified")
    }),
    ("per-model overrides win after the base and restore exactly", { f in
        f.backend.devices["101"]?.modelID = "2131:326"
        f.backend.devices["102"]?.modelID = "333:444"
        let baseline = f.backend.devices
        let override = KeyboardOverride(name: "Test keyboard", keys: [.control: .control, .home: .end])
        try f.options { $0.glOverrides = ["2131:326": override] }
        _ = try f.controller.select(.windows)
        let ctrl = String(PresetKey.control.usages[0]), home = String(PresetKey.home.usages[0])
        try expect(f.backend.devices["101"]?.map[ctrl] == PresetKey.control.usages[0], "override cancels the base swap on the identified model")
        try expect(f.backend.devices["102"]?.map[ctrl] == PresetKey.command.usages[0], "other model still follows the base")
        try expect(f.backend.devices["101"]?.map[home] == PresetKey.end.usages[0] && f.backend.devices["102"]?.map[home] == nil, "navigation override is model-scoped")
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "readback includes the override")
        _ = try f.controller.select(.presetA)
        try expect(f.backend.devices == baseline, "blank A restores GL without inheriting overrides")
        try f.options { $0.presetA = KeyboardPreset(overrides: ["333:444": override]) }
        _ = try f.controller.select(.presetA)
        try expect(f.backend.devices["102"]?.map[home] == PresetKey.end.usages[0] && f.backend.devices["101"]?.map[home] == nil, "A's own override")
        _ = try f.controller.select(.off)
        try expect(f.backend.devices == baseline, "Return restores both devices")
    }),
    ("live Home/End can replace and release the Cocoa fallback while a preset is active", { f in
        _ = try f.controller.select(.windows)
        let maps = f.backend.devices
        try expect(try f.controller.binding.matches(), "fallback is applied")
        try f.options { $0.slackHomeEnd = true }
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "live mode restores the Cocoa file")
        try expect(f.backend.devices == maps, "the HID map does not need to cycle")
        _ = try f.controller.setHomeEnd(false)
        _ = try f.controller.setHomeEnd(true)
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "live settings stay out of the Cocoa file")
        try f.options { $0.slackHomeEnd = false }
        try expect(try f.controller.binding.matches(), "Cocoa fallback returned")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("opening an existing active line-edge preset adopts live input once, independent of login", { f in
        _ = try f.controller.select(.windows)
        try expect(try f.controller.binding.matches(), "old install used Cocoa bindings")
        try f.controller.preferLiveHomeEnd()
        let state = try f.controller.state()
        try expect(state.wantsLiveHomeEnd && state.needsKeyboardAgent && !state.options.automatic, "live needs a session worker by itself")
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "only the app-owned Cocoa bindings were restored")
        try f.controller.preferLiveHomeEnd()
        try expect(try f.controller.state().revision == state.revision, "the upgrade is idempotent")
        _ = try f.controller.select(.off)
        try expect(try !f.controller.state().needsKeyboardAgent, "no session worker for an inactive live profile")
        try f.original()
    }),
    ("a saved AppKit-only choice remains in place when opening the app", { f in
        try f.options { $0.slackHomeEnd = false; $0.presetA = KeyboardPreset(homeEnd: true) }
        let state = try f.controller.select(.presetA)
        try f.controller.preferLiveHomeEnd()
        try expect(try f.controller.state().revision == state.revision, "explicit fallback is left alone")
        try expect(try !f.controller.state().needsKeyboardAgent && f.controller.binding.matches(), "Cocoa keeps working without a session worker")
    }),
    ("Game audio and AWDL can change live without re-entering Game", { f in
        _ = try f.controller.select(.game)
        let prefs = f.backend.prefs
        f.backend.calls = []
        _ = try f.controller.setGameOption(airPods: true)
        try expect(f.backend.audio?.running == true && (try f.controller.state().activeOptions.airPods), "audio acquired live")
        _ = try f.controller.setGameOption(awdl: true)
        try expect(f.backend.awdlValue == false && (try f.controller.state().activeOptions.awdl), "AWDL acquired live")
        f.backend.cancelAWDL = true
        try fails { _ = try f.controller.setGameOption(awdl: false) }
        try expect(try f.controller.state().activeOptions.awdl && f.backend.awdlValue == false, "declined request keeps the active value")
        _ = try f.controller.setGameOption(awdl: false)
        _ = try f.controller.setGameOption(airPods: false)
        try expect(f.backend.audio?.running == false && f.backend.awdlValue == true, "both resources released live")
        try expect(f.backend.prefs == prefs && f.backend.calls == ["audio", "awdl", "awdl", "audio-stop"], "no other Game resource was cycled")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("physical copy, Chrome tab switching, and input-source chords produce the intended logical keys", { f in
        _ = try f.controller.select(.windows)
        let sides: [(control: UInt64, command: UInt64, option: UInt64)] = [
            (0x7000000E0, 0x7000000E3, 0x7000000E2), (0x7000000E4, 0x7000000E7, 0x7000000E6)
        ]
        for keyboard in f.backend.devices.values {
            func logical(_ physical: [UInt64]) -> [UInt64] {
                physical.map { keyboard.map[String($0)] ?? $0 }
            }
            for (control, command, option) in sides {
                try expect(logical([control, 0x700000006]) == [command, 0x700000006], "physical Ctrl+C becomes Command+C")
                for arrow: UInt64 in [0x70000004F, 0x700000050] {
                    try expect(logical([control, option, arrow]) == [command, option, arrow], "physical Ctrl+Option+arrow switches Chrome tabs")
                }
                try expect(logical([command, 0x70000002C]) == [control, 0x70000002C], "physical Cmd+Space becomes Control+Space")
            }
        }
        try expect(homeBindings.count == 12 && homeBindings["@\u{F729}"] == "moveToBeginningOfDocument:", "physical Ctrl bindings")
        _ = try f.controller.select(.off)
        try f.original()
    }),
    ("any Windows-layout external keyboard shares the same physical shortcuts with a built-in Mac", { f in
        f.backend.devices["101"]?.name = "Unknown external keyboard"
        f.backend.devices["101"]?.builtIn = nil
        f.backend.devices["103"] = Keyboard(id: "103", name: "Another external keyboard", map: [:], builtIn: false)
        let baseline = f.backend.devices
        _ = try f.controller.select(.windows)

        let control: UInt64 = 0x7000000E0, option: UInt64 = 0x7000000E2, command: UInt64 = 0x7000000E3
        for (id, optionPosition, commandPosition) in [("101", command, option), ("102", option, command), ("103", command, option)] {
            guard let keyboard = f.backend.devices[id] else { throw KLFailure("Missing keyboard fixture.") }
            func logical(_ physical: [UInt64]) -> [UInt64] {
                physical.map { keyboard.map[String($0)] ?? $0 }
            }
            for arrow: UInt64 in [0x70000004F, 0x700000050] {
                try expect(logical([control, optionPosition, arrow]) == [command, option, arrow], "Ctrl then the middle key moves tabs")
                try expect(logical([optionPosition, control, arrow]) == [option, command, arrow], "the reverse key-down order produces the same shortcut")
            }
            try expect(logical([commandPosition, 0x70000002C]) == [control, 0x70000002C], "the key next to Space switches input sources")
            try expect(logical([control, 0x700000006]) == [command, 0x700000006], "Ctrl+C copies under either layout")
        }
        let keyboards = try f.backend.keyboards()
        try expect(GameShortcutChord.detect(in: keyboards, preset: KeyboardPreset(order: .pc)) == .commandOption, "the helper can register Command+Option on both orders")
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "both keyboard orders verify")
        _ = try f.controller.select(.off)
        try expect(f.backend.devices == baseline, "both device baselines are restored")
    }),
    ("reapplying Windows upgrades the last build's active Realforce map and keeps its original baseline", { f in
        let original = Keyboard(id: "101", name: "REALFORCE 87 US", map: legacyModifierMap, builtIn: false)
        f.backend.devices[original.id] = original
        let applied = try f.controller.select(.windows)
        let leftOption = String(0x7000000E2), leftCommand = String(0x7000000E3)

        // Build 100 treated the Realforce as a Mac layout and cleared both Option sources.
        try f.controller.store.withLock {
            var old = applied
            let owner = KeyboardOwner(identity: KeyboardIdentity(boot: f.backend.boot, id: original.id),
                                      before: legacyModifierMap.filter { modifierMap[$0.key] != $0.value },
                                      after: modifierMap.filter { legacyModifierMap[$0.key] != $0.value },
                                      cleared: optionKeyUsages.map { String($0) })
            old.keyboards = old.keyboards.filter { $0.identity.id != original.id } + [owner]
            f.backend.devices[original.id]?.map = modifierMap
            try f.controller.store.save(&old)
        }
        let stale = try f.controller.inspect().keyboardReadback
        try expect(stale?.matching == 1 && stale?.total == 2, "the last build's Realforce map cannot verify as correct")
        _ = try f.controller.select(.windows)
        try expect(f.backend.devices[original.id]?.map[leftCommand] == 0x7000000E2, "the middle key is Option again")
        try expect(f.backend.devices[original.id]?.map[leftOption] == 0x7000000E0, "the Space-adjacent key is Control again")
        try f.mapped()
        _ = try f.controller.select(.off)
        try expect(f.backend.devices[original.id] == original, "the independently configured six-key map is restored exactly")
    }),
    ("external Mac order is a shared preference applied on the next Windows selection", { f in
        f.backend.devices["101"]?.builtIn = false
        _ = try f.controller.select(.windows)
        let source = String(0x7000000E3), builtIn = f.backend.devices["102"]
        try expect(f.backend.devices["101"]?.map[source] == 0x7000000E2, "Windows order is the external default")
        try f.options { $0.externalKeyboardOrder = .mac }
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == true, "readback uses the applied order until reselected")
        try expect(f.backend.devices["101"]?.map[source] == 0x7000000E2, "saving alone does not change the live map")
        _ = try f.controller.select(.windows)
        try expect(f.backend.devices["101"]?.map[source] == 0x7000000E0, "the external Cmd position follows Mac order")
        try expect(f.backend.devices["102"] == builtIn, "built-in layout stays Mac order")
        try f.mapped()
    }),
    ("old keyboard recovery journals still load and upgrade through normal Windows reapplication", { f in
        try f.controller.store.withLock {
            var old = try f.controller.store.load()
            old.mode = .windows
            for var keyboard in try f.backend.keyboards() {
                let identity = KeyboardIdentity(boot: f.backend.boot, id: keyboard.id)
                let before = keyboard.map.filter { legacyModifierMap[$0.key] != nil }
                old.observed.append(identity)
                old.keyboards.append(KeyboardOwner(identity: identity, before: before, after: legacyModifierMap))
                keyboard.map.merge(legacyModifierMap) { _, new in new }
                f.backend.devices[keyboard.id] = keyboard
            }
            try f.controller.store.save(&old)
        }
        try expect(try f.controller.state().keyboards.allSatisfy { $0.cleared == nil }, "previous journal without cleared sources is readable")
        try expect(try f.controller.inspect().keyboardReadback?.allMatch == false, "earlier cycle does not verify as the new profile")
        _ = try f.controller.select(.windows)
        try f.mapped()
        _ = try f.controller.select(.off)
        try f.original()
    }),
    ("Windows clears prior Option remaps even when Ctrl and Cmd already match, then restores them in Original", { f in
        let option = String(0x7000000E2)
        for id in f.backend.devices.keys {
            f.backend.devices[id]?.map.merge(modifierMap) { _, new in new }
            f.backend.devices[id]?.map[option] = 0x7000000E0
        }
        let baseline = f.backend.devices
        _ = try f.controller.select(.windows)
        try f.mapped()
        let owned = try f.controller.state().keyboards
        try expect(owned.count == 2 && owned.allSatisfy { $0.after.isEmpty && $0.cleared == [option] }, "backup records removal without a replacement")
        _ = try f.controller.select(.off)
        try expect(f.backend.devices == baseline, "the exact previous Option maps are restored")
    }),
    ("Game shortcut follows the physical keys of the selected layout and device overrides", { _ in
        let gl = KeyboardPreset(order: .pc)
        var external = Keyboard(id: "173", name: "PC", map: [:], builtIn: false)
        external.map = external.assignments(for: gl)
        let builtIn = Keyboard(id: "174", name: "Mac", map: modifierMap, builtIn: true)
        try expect(GameShortcutChord.detect(in: [external, builtIn], preset: gl) == .commandOption,
                   "adaptive GL uses left Win on PC and Option on Mac")
        var mixed = gl
        mixed.overrides["456:789"] = KeyboardOverride(name: "Mac external", externalOrder: .mac)
        var macExternal = Keyboard(id: "175", name: "Mac external", map: [:], builtIn: false, modelID: "456:789")
        macExternal.map = macExternal.assignments(for: mixed)
        try expect(GameShortcutChord.detect(in: [external, macExternal, builtIn], preset: mixed) == .commandOption,
                   "each external keyboard uses its own saved key order")
        try expect(GameShortcutChord.detect(in: [external]) == nil, "Game/Original use the physical Alt key even with an independent GL map")
        let control = PresetKey.control.usages, option = PresetKey.option.usages, command = PresetKey.command.usages
        external.map[String(control[0])] = control[0]
        external.map[String(control[1])] = control[1]
        try expect(GameShortcutChord.detect(in: [external], preset: gl) == .controlOption, "GL override keeps physical left Win and right Alt")
        try expect(GameShortcutChord.detect(in: [external, builtIn], preset: gl) == nil, "conflicting logical shortcuts cannot be registered globally")
        external.map[String(option[1])] = command[1]
        try expect(GameShortcutChord.detect(in: [external], preset: gl) == nil, "asymmetric outputs conflict")
        external.map = [String(control[1]): option[1], String(option[1]): control[1]]
        try expect(GameShortcutChord.detect(in: [external]) == nil, "mixed left and right keys must work too")
        external.map = [String(0x70000000A): 0x70000000B]
        try expect(GameShortcutChord.detect(in: [external]) == nil, "remapped G cannot activate the physical shortcut")
    }),
    ("a held Game shortcut cannot toggle a newer profile or changed settings", { f in
        try f.options { $0.shortcut = true }
        let pressed = try f.controller.select(.windows)
        let changed = try f.controller.assignLayout(.permutation(.forwardCycle), to: .presetA)
        let calls = f.backend.calls
        let release = try f.controller.toggleFromShortcut(expectedRevision: pressed.revision)
        try expect(release == changed && f.backend.calls == calls, "stale key release preserves the newer slot")
        try f.options { $0.automatic = true }
        let settings = try f.controller.state()
        try expect(try f.controller.toggleFromShortcut(expectedRevision: changed.revision) == settings,
                   "settings changes also invalidate an already-held gesture")
        try expect(try f.controller.toggleFromShortcut(expectedRevision: settings.revision).mode == .game,
                   "a fresh press on the current profile still toggles")
    }),
    ("rapid shortcut reconfiguration restores the desired registration after its predecessor exits", { f in
        let executable = f.temp.appendingPathComponent("fake-shortcut")
        try Disk.atomic(Data("#!/bin/sh\nprintf R\nexec /bin/cat >/dev/null\n".utf8), to: executable, mode: 0o700)
        let shortcut = AgentShortcut(executableURL: executable, pressed: {}, changed: {})
        func waitFor(_ status: AgentShortcut.Status) throws {
            let timeout = Date().addingTimeInterval(4)
            while shortcut.status != status && Date() < timeout {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            try expect(shortcut.status == status, "shortcut helper reached requested state")
        }
        defer { shortcut.configure(nil) }
        shortcut.configure(1)
        try waitFor(.registered)
        shortcut.configure(2)
        shortcut.configure(1)
        try waitFor(.registered)
        shortcut.configure(nil)
        try waitFor(.unavailable)
    }),
    ("the physical mode hotkey follows native, corrected, and earlier modifier layouts", { _ in
        func keyboard(_ map: KeyMap) -> Keyboard { Keyboard(id: "101", name: "Keyboard", map: map, builtIn: true) }
        try expect(GameShortcutChord.detect(in: [keyboard([:])]) == .controlOption, "Control+Option")
        try expect(GameShortcutChord.detect(in: [keyboard(modifierMap)]) == .commandOption, "Command+Option")
        try expect(GameShortcutChord.detect(in: [keyboard(legacyModifierMap)]) == .commandControl, "Command+Control")
        try expect(GameShortcutChord.detect(in: [keyboard(modifierMap), keyboard(legacyModifierMap)]) == nil, "mixed mappings are ambiguous")
    }),
    ("Slack Home and End send native line or document motions with Shift preserved", { _ in
        for (source, line, document) in [(kVK_Home, kVK_LeftArrow, kVK_UpArrow), (kVK_End, kVK_RightArrow, kVK_DownArrow)] {
            let code = CGKeyCode(source)
            for input in [CGEventFlags(), [.maskShift], [.maskSecondaryFn]] {
                let output = SlackHomeEndKey.replacement(for: code, flags: input)
                try expect(output?.code == CGKeyCode(line) && output?.flags.contains(.maskCommand) == true, "line motion")
                try expect(output?.flags.contains(.maskShift) == input.contains(.maskShift), "optional selection")
            }
            let selection = SlackHomeEndKey.replacement(for: code, flags: [.maskCommand, .maskShift])
            try expect(selection?.code == CGKeyCode(document) && selection?.flags.contains(.maskShift) == true, "document selection")
            try expect(SlackHomeEndKey.replacement(for: code, flags: [.maskControl])?.code == CGKeyCode(document), "logical Control moves across the document")
            try expect(SlackHomeEndKey.replacement(for: code, flags: [.maskAlternate]) == nil, "leave Option combinations alone")
        }
        try expect(SlackHomeEndKey.replacement(for: CGKeyCode(kVK_ANSI_A), flags: []) == nil, "other keys are untouched")
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Home), keyDown: true) else {
            throw KLFailure("Could not create a local keyboard event.")
        }
        SlackHomeEndKey.replacement(for: CGKeyCode(kVK_Home), flags: [])?.apply(to: event)
        try expect(event.getIntegerValueField(.keyboardEventKeycode) == kVK_LeftArrow && event.flags.contains(.maskCommand), "forward the native Command+Left event")
    }),
    ("Live Home/End excludes terminal apps and secure text fields", { _ in
        for application in ["com.googlecode.iterm2", "com.apple.Terminal", "com.mitchellh.ghostty",
                            "dev.unknown.terminal", "com.microsoft.VSCode", nil] as [String?] {
            try expect(!LiveHomeEndScope.supportsApplication(application), "no input tap on an unsupported app")
        }
        try expect(LiveHomeEndScope.supportsApplication("com.apple.finder"), "Finder rename is supported")
        try expect(LiveHomeEndScope.supportsApplication("com.tinyspeck.slackmacgap"), "Slack composition is supported")
        try expect(LiveHomeEndScope.supportsApplication("notion.id"), "Notion composition is supported")
        try expect(!LiveHomeEndScope.supportsFocus(role: "AXTextField", subrole: "AXSecureTextField") { true },
                   "secure field remains untouched even in a supported app")
        try expect(!LiveHomeEndScope.supportsFocus(role: "AXSecureTextField", subrole: nil) { true },
                   "a secure role remains untouched")
        try expect(LiveHomeEndScope.supportsFocus(role: "AXTextArea", subrole: nil) { false }, "ordinary editor is supported")
        try expect(!LiveHomeEndScope.supportsFocus(role: "AXWebArea", subrole: nil) { false }, "read-only web area is skipped")
        for arrow in [kVK_LeftArrow, kVK_RightArrow] {
            let flagsToTest: [CGEventFlags] = [[], .maskSecondaryFn, [.maskSecondaryFn, .maskNumericPad]]
            for flags in flagsToTest {
                try expect(SlackHomeEndKey.replacement(for: CGKeyCode(arrow), flags: flags) == nil,
                           "arrow keycodes stay untouched even when macOS supplies function flags")
            }
        }
    }),
    ("installing and removing zsh Home and End preserves user startup content and metadata", { f in
        let terminal = TerminalHomeEnd(paths: f.paths, home: f.temp)
        let initial = Data("export SAMPLE=yes".utf8)
        try Disk.atomic(initial, to: terminal.startupFile, mode: 0o640)
        let attribute = "com.giyeoklee.keymaplikewindows.test"
        var value: UInt8 = 42
        try expect(setxattr(terminal.startupFile.path, attribute, &value, 1, 0, 0) == 0, "set fixture metadata")
        try expect(terminal.status() == .missing, "starts uninstalled")
        try expect(terminal.setInstalled(true) == .installed, "install managed section")
        try expect(terminal.setInstalled(true) == .installed, "repeated installation is idempotent")
        guard let installed = try Disk.read(terminal.startupFile) else { throw KLFailure("Missing zshrc") }
        try expect(installed.0 == initial + Data([10]) + TerminalHomeEnd.block, "contains exactly one section")
        try expect(installed.1 == 0o640, "mode preserved")
        var actual: UInt8 = 0
        try expect(getxattr(terminal.startupFile.path, attribute, &actual, 1, 0, 0) == 1 && actual == value,
                   "extended metadata preserved")
        try expect(terminal.setInstalled(false) == .missing, "remove managed section")
        try expect(Disk.read(terminal.startupFile)?.0 == initial, "restores exact initial bytes without a final newline")
    }),
    ("zsh Home and End respects dotfile symlinks and changed managed blocks", { f in
        let terminal = TerminalHomeEnd(paths: f.paths, home: f.temp)
        let target = f.temp.appendingPathComponent("dotfiles/zshrc")
        let initial = Data("# user text\n".utf8)
        try Disk.atomic(initial, to: target)
        try FileManager.default.createSymbolicLink(at: terminal.startupFile, withDestinationURL: target)
        _ = try terminal.setInstalled(true)
        try expect(FileManager.default.destinationOfSymbolicLink(atPath: terminal.startupFile.path) == target.path, "link retained")
        let foreign = Data("# BEGIN Keymap Like Windows zsh Home/End\n# user changed the block\n# END Keymap Like Windows zsh Home/End\n".utf8)
        try Disk.atomic(foreign, to: target)
        do { _ = try terminal.setInstalled(false); throw KLFailure("Expected changed block to be rejected") }
        catch let error as KLFailure { try expect(error.message.contains("changed or duplicate"), "specific collision diagnosis") }
        try expect(Disk.read(target)?.0 == foreign, "changed lines kept byte for byte")
    }),
    ("terminal integrations select the shell configuration and honor custom locations", { f in
        let dotfiles = f.temp.appendingPathComponent("dotfiles", isDirectory: true)
        let inputrc = dotfiles.appendingPathComponent("readline.conf")
        let env = ["ZDOTDIR": dotfiles.path, "INPUTRC": inputrc.path, "XDG_CONFIG_HOME": dotfiles.path]
        try expect(TerminalShell.zsh.configurationFile(in: f.temp, environment: env) == dotfiles.appendingPathComponent(".zshrc"),
                   "zsh startup directory")
        try expect(TerminalShell.bash.configurationFile(in: f.temp, environment: env) == inputrc, "custom Readline file")
        try expect(TerminalShell.fish.configurationFile(in: f.temp, environment: env) == dotfiles.appendingPathComponent("fish/config.fish"),
                   "fish XDG config directory")
        let manual = f.temp.appendingPathComponent("other.inputrc")
        let alternate = TerminalHomeEnd(paths: f.paths, home: f.temp, shell: .bash, startupFile: manual, environment: env)
        _ = try alternate.setInstalled(true)
        try expect(Disk.info(manual) != nil && Disk.info(inputrc) == nil, "chosen configuration takes precedence")
        _ = try alternate.setInstalled(false)
        try expect(Disk.info(manual) == nil, "remove a file created solely for the integration")
    }),
    ("Bash and fish install shell-local Home and End without changing startup text around their blocks", { f in
        let bash = TerminalHomeEnd(paths: f.paths, home: f.temp, shell: .bash)
        let fish = TerminalHomeEnd(paths: f.paths, home: f.temp, shell: .fish)
        let readline = Data("# Custom Readline settings\nset editing-mode vi\n".utf8)
        let fishConfig = Data("# Custom fish settings\nset -gx KLW_TEST yes\n".utf8)
        try Disk.atomic(readline, to: bash.startupFile)
        try Disk.atomic(fishConfig, to: fish.startupFile)
        for (integration, original) in [(bash, readline), (fish, fishConfig)] {
            try expect(integration.setInstalled(true) == .installed, "install \(integration.shell.name)")
            try expect(integration.status() == .installed, "read installed \(integration.shell.name) settings")
            guard let live = try Disk.read(integration.startupFile)?.0 else { throw KLFailure("Missing shell config") }
            let text = String(decoding: live, as: UTF8.self)
            try expect(live.starts(with: original), "retain original configuration")
            try expect(text.contains("\\e[7~") || text.contains("\\e\\[7~"), "Home sequence provided")
            try expect(text.contains("beginning-of-line") && text.contains("end-of-line"), "editor motions configured")
            try expect(!text.contains("TERM_PROGRAM") && !text.contains("\\C-a"), "app-independent native key sequences")
            let check = try integration.setInstalled(false)
            try expect(check == .missing && Disk.read(integration.startupFile)?.0 == original, "remove only app bindings")
        }
    }),
    ("macOS Terminal profile forwards real Home and End while preserving other key definitions", { _ in
        let raw = try AppleTerminalProfile.data(basicSettings: ["FontAntialias": true], keys: ["F704": "\u{1B}OP"])
        let profile = try PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any]
        let keys = profile?["keyMapBoundKeys"] as? [String: String]
        try expect(profile?["FontAntialias"] as? Bool == true && profile?["type"] as? String == "Window Settings", "native profile data retained")
        try expect(keys == ["F704": "\u{1B}OP", "F729": "\u{1B}OH", "F72B": "\u{1B}OF"], "only true Home and End mappings added")
    }),
    ("first open is read-only for system settings", { f in
        let snap = try f.controller.inspect(); try expect(snap.journal.mode == .off, "initial Off")
        try expect(snap.journal.options.homeEnd && !snap.journal.activeOptions.homeEnd, "Home/End enabled by default, not applied in Original")
        try expect(f.backend.calls.isEmpty, "no system writes on first open")
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "initialization leaves the user's bindings unchanged")
    }),
    ("Windows readback distinguishes verification, partial matches, and unavailable services", { f in
        _ = try f.controller.select(.windows)
        let verified = try f.controller.inspect().keyboardReadback
        try expect(verified?.allMatch == true && verified?.matching == 2 && verified?.total == 2, "fully verified")
        f.backend.devices["102"]?.map = [:]
        let partial = try f.controller.inspect().keyboardReadback
        try expect(partial?.allMatch == false && partial?.matching == 1 && partial?.total == 2, "one mismatched service")
        f.backend.keyboardReadDenied = true
        try expect(try f.controller.inspect().keyboardReadback == nil, "readback failure stays unavailable")
    }),
    ("GL resolves mixed external layouts per model and restores each service", { f in
        let pc = Keyboard(id: "203", name: "PC", map: [:], builtIn: false, modelID: "1:1")
        let mac = Keyboard(id: "204", name: "Mac", map: [:], builtIn: false, modelID: "2:2")
        f.backend.devices[pc.id] = pc
        f.backend.devices[mac.id] = mac
        try f.options { $0.glOverrides = [
            "2:2": KeyboardOverride(name: mac.name, keys: [.home: .end], externalOrder: .mac),
            "built-in": KeyboardOverride(name: "MacBook", keys: [.end: .home])
        ] }
        let sourceWin = String(PresetKey.command.usages[0])
        let sourceAlt = String(PresetKey.option.usages[0])
        let sourceEnd = String(PresetKey.end.usages[0])
        _ = try f.controller.select(.windows)
        try expect(f.backend.devices[pc.id]?.map[sourceWin] == PresetKey.option.usages[0] &&
                   f.backend.devices[pc.id]?.map[sourceAlt] == PresetKey.control.usages[0], "PC model uses the external default")
        try expect(f.backend.devices[mac.id]?.map[sourceWin] == PresetKey.control.usages[0] &&
                   f.backend.devices[mac.id]?.map[sourceAlt] == nil, "Mac model retains native Option")
        try expect(f.backend.devices["101"]?.map[sourceEnd] == PresetKey.home.usages[0] &&
                   f.backend.devices[mac.id]?.map[sourceEnd] == nil, "built-in fallback does not affect external models")
        f.backend.devices.removeValue(forKey: mac.id)
        let fresh = Keyboard(id: "205", name: mac.name, map: [:], builtIn: false, modelID: mac.modelID)
        f.backend.devices[fresh.id] = fresh
        _ = try f.controller.resume(origin: .device)
        try expect(f.backend.devices[fresh.id]?.map[sourceWin] == PresetKey.control.usages[0], "model order survives a new service ID")
        try expect(f.backend.devices[fresh.id]?.map[String(PresetKey.home.usages[0])] == PresetKey.end.usages[0], "per-key override layers over model order")
        _ = try f.controller.assignLayout(.permutation(.swapOptionCommand), to: .windows)
        try expect(f.backend.devices[fresh.id]?.map[sourceWin] == PresetKey.option.usages[0], "fixed layout uses its own permutation")
        _ = try f.controller.select(.off)
        try expect(f.backend.devices[pc.id] == pc && f.backend.devices[fresh.id] == fresh &&
                   f.backend.devices["101"] == f.originalDevices["101"], "Original restores all three baselines")
    }),
    ("every pair of fixed and adaptive slots restores the same mappings across an A-B-A cycle", { f in
        f.backend.devices["101"]?.builtIn = false
        let baseline = f.backend.devices
        try f.options { $0.homeEnd = false }
        let layouts: [PresetLayout] = [.automatic(.pc), .automatic(.mac)] + ModifierPermutation.allCases.map(PresetLayout.permutation)
        let isolated = try layouts.map { layout in
            _ = try f.controller.assignLayout(layout, to: .windows)
            let result = f.backend.devices
            _ = try f.controller.select(.off)
            try expect(f.backend.devices == baseline, "isolated layout restores baseline")
            return (layout, result)
        }
        for (a, appliedA) in isolated {
            _ = try f.controller.assignLayout(a, to: .windows)
            for (b, appliedB) in isolated {
                _ = try f.controller.assignLayout(b, to: .presetA)
                try expect(f.backend.devices == appliedB, "slot B depends only on its layout")
                _ = try f.controller.select(.windows)
                try expect(f.backend.devices == appliedA, "returning to A reproduces the isolated mapping")
            }
            _ = try f.controller.select(.off)
            try expect(f.backend.devices == baseline, "Original restores each device after cycling")
        }
    }),
    ("override-only readback counts the assigned models and reports an unplugged model", { f in
        f.backend.devices["101"]?.modelID = "1:2"
        try f.options { $0.presetA = KeyboardPreset(overrides: ["1:2": KeyboardOverride(name: "First", keys: [.home: .end])]) }
        _ = try f.controller.select(.presetA)
        let present = try f.controller.inspect()
        try expect(present.keyboardReadback?.total == 1 && present.keyboardReadback?.allMatch == true &&
                   present.features.contains { $0.detail == "1 of 1 assigned keyboard services match" }, "details and main window use the same denominator")
        f.backend.devices.removeValue(forKey: "101")
        let waiting = try f.controller.inspect()
        try expect(waiting.keyboardReadback?.total == 0 && waiting.keyboardReadback?.allMatch == false &&
                   waiting.devices.count == 1, "a readable but unassigned keyboard is distinct from a failed HID read")
    }),
    ("Test Keys shows the actual received chord and leaves Home or End to AppKit", { _ in
        func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, _ code: Int, _ text: String) throws -> NSEvent {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: 0, windowNumber: 0, context: nil,
                                               characters: text, charactersIgnoringModifiers: text,
                                               isARepeat: false, keyCode: UInt16(code)) else {
                throw KLFailure("Could not create a local test event.")
            }
            return event
        }
        let keys = KeyTestState()
        let command = try KeyTestStroke(event(.flagsChanged, .command, kVK_Command, ""))
        keys.receive(command, type: .flagsChanged)
        try expect(keys.held == .command && keys.lastInput == "⌘", "modifier-only event")
        let copy = try KeyTestStroke(event(.keyDown, .command, kVK_ANSI_C, "c"))
        keys.receive(copy, type: .keyDown)
        try expect(keys.held.contains(.command) && keys.lastInput == "⌘ + C" && !copy.movesInSample, "received Command chord")
        keys.receive(try KeyTestStroke(event(.keyUp, [], kVK_ANSI_C, "c")), type: .keyUp)
        try expect(keys.held.isEmpty && keys.lastInput == "⌘ + C", "release clears highlights and keeps last input")
        let home = try KeyTestStroke(event(.keyDown, .shift, kVK_Home, "\u{F729}"))
        let end = try KeyTestStroke(event(.keyDown, [], kVK_End, ""))
        try expect(home.description == "⇧ + Home" && home.movesInSample, "Shift-Home is passed to the real text view")
        try expect(end.description == "End" && end.movesInSample, "End is identified even without a character payload")
    }),
    ("Test Keys reports actual caret coordinates and selections", { _ in
        let text = "abc\nxyz"
        try expect(KeyTestSample.position(NSRange(location: 0, length: 0), in: text) == "Line 1 · Column 1", "first line start")
        try expect(KeyTestSample.position(NSRange(location: 7, length: 0), in: text) == "Line 2 · Column 4", "second line end")
        try expect(KeyTestSample.position(NSRange(location: 1, length: 4), in: text) == "Selection · 1:2–2:2", "both ends of a selection")
    }),
    ("Mac Defaults reviews native keyboard changes and backs up the exact prior values", { f in
        let key = SavedModifierMapping.prefix + "1452-1-0"
        f.backend.savedModifiers = [
            try SavedModifierMapping(scope: .any, key: key, value: [[
                "HIDKeyboardModifierMappingSrc": UInt64(0x7000000E0),
                "HIDKeyboardModifierMappingDst": UInt64(0x7000000E3)
            ]], forced: false),
            try SavedModifierMapping(scope: .current, key: key, value: [[
                "HIDKeyboardModifierMappingSrc": 0, "HIDKeyboardModifierMappingDst": -1
            ]], forced: false)
        ]
        f.backend.eventHandlers = ["A keyboard utility"]
        let journal = try f.controller.state()
        let review = try f.controller.reviewKeyboardDefaults()
        try expect(review.hasChanges && review.modifiers == f.backend.savedModifiers, "review contains both saved preference scopes")
        try expect(review.bindings == f.originalBinding && review.keyboardHandlers == ["A keyboard utility"], "review contains Cocoa and keyboard-handler evidence")
        try expect(f.backend.calls.isEmpty, "scan makes no writes")
        let backupURL = try f.controller.resetKeyboardDefaults(reviewed: review)
        guard let (bytes, mode) = try Disk.read(backupURL) else { throw KLFailure("Missing reset backup") }
        let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
        let backup = try JSONDecoder().decode(KeyboardResetBackup.self, from: envelope.payload)
        try expect(mode == 0o600 && envelope.sha256 == Store.digest(envelope.payload) && backup.before == review, "protected backup stores all reviewed values")
        try expect(try !f.controller.reviewKeyboardDefaults().hasChanges, "verified empty native settings")
        try expect(try f.controller.state() == journal, "Original journal and options are preserved")
        try expect(f.backend.prefs == f.originalPrefs && f.backend.mouse == 0, "unrelated preferences and mouse are preserved")
    }),
    ("Mac Defaults requires Original and leaves its ordinary restoration intact", { f in
        let review = try f.controller.reviewKeyboardDefaults()
        _ = try f.controller.select(.windows)
        let calls = f.backend.calls
        try fails { _ = try f.controller.reviewKeyboardDefaults() }
        try fails { _ = try f.controller.resetKeyboardDefaults(reviewed: review) }
        try expect(f.backend.calls == calls, "active profile prevents factory reset")
        _ = try f.controller.select(.off)
        try f.original()
        try expect(try f.controller.reviewKeyboardDefaults() == review, "only restored baselines are reviewed")
    }),
    ("Mac Defaults blocks a remapper or managed preference before backing up or writing", { f in
        f.backend.conflicts = ["Karabiner's remapping service is running."]
        f.backend.savedModifiers = [try SavedModifierMapping(scope: .current, key: SavedModifierMapping.prefix + "1452-1-0",
                                                            value: [], forced: true)]
        let review = try f.controller.reviewKeyboardDefaults()
        try expect(review.blockers.count == 2, "review explains both blockers")
        try fails { _ = try f.controller.resetKeyboardDefaults(reviewed: review) }
        try expect(f.backend.calls.isEmpty, "blocked reset writes nothing")
        try expect(try Disk.info(f.paths.keyboardResetBackups) == nil, "blocked reset creates no backup")
    }),
    ("Mac Defaults rejects changed mappings and unsafe bindings before any reset", { f in
        let review = try f.controller.reviewKeyboardDefaults()
        try Disk.atomic(Data("{ newer = \"leave:\"; }".utf8), to: f.paths.bindings)
        try fails { _ = try f.controller.resetKeyboardDefaults(reviewed: review) }
        try expect(f.backend.calls.isEmpty, "stale review results in no writes")
        try Disk.removeOwned(f.paths.bindings)
        try FileManager.default.createSymbolicLink(at: f.paths.bindings, withDestinationURL: f.temp.appendingPathComponent("elsewhere"))
        try fails { _ = try f.controller.reviewKeyboardDefaults() }
        try expect(try Disk.info(f.paths.keyboardResetBackups) == nil, "unsafe bindings are rejected before backup")
    }),
    ("Mac Defaults keeps the backup after a partial write and allows another reviewed reset", { f in
        let invalidBindings = Data("not a key bindings dictionary".utf8)
        try Disk.atomic(invalidBindings, to: f.paths.bindings)
        let review = try f.controller.reviewKeyboardDefaults()
        try expect(review.bindings.data == invalidBindings, "malformed file is reviewed as raw bytes")
        f.backend.failAfter = "keyboard-101"
        try fails { _ = try f.controller.resetKeyboardDefaults(reviewed: review) }
        try expect(try f.controller.binding.snapshot(validatingDictionary: false).data == invalidBindings, "stopped before touching other resources")
        let files = try FileManager.default.contentsOfDirectory(atPath: f.paths.keyboardResetBackups.path)
        try expect(files.count == 1, "backup exists after partial reset")
        let retry = try f.controller.reviewKeyboardDefaults()
        try expect(retry != review, "new scan reflects the partial write")
        _ = try f.controller.resetKeyboardDefaults(reviewed: retry)
        try expect(try !f.controller.reviewKeyboardDefaults().hasChanges, "successful retry cleared remaining settings")
        try expect(try Disk.info(f.paths.keyboardResetBackups.appendingPathComponent(files[0])) != nil, "prior backup remains")
    }),
    ("default Windows profile includes Home/End", { f in
        _ = try f.controller.select(.windows)
        try expect(try f.controller.binding.matches(), "default Home/End saved")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Karabiner job detection distinguishes PIDs, registrations, and unreadable services", { _ in
        typealias Job = KarabinerActivity.JobState
        try expect(Job(CommandResult(status: 0, stdout: "\tstate = running\n\tpid = 416\n", stderr: "")) == .running, "running job")
        try expect(Job(CommandResult(status: 0, stdout: "\tstate = not running\n\tlast exit code = 0\n", stderr: "")) == .inactive, "registered job")
        try expect(Job(CommandResult(status: 113, stdout: "", stderr: "Could not find service")) == .inactive, "missing job")
        try expect(Job(CommandResult(status: 1, stdout: "", stderr: "Operation not permitted")) == .unavailable, "inaccessible job")
    }),
    ("Karabiner settings, updater, idle core and DriverKit extension do not block", { _ in
        let registered: [String: KarabinerActivity.JobState] = [
            "system/org.pqrs.service.daemon.Karabiner-Core-Service-v3": .running,
            "system/org.pqrs.service.daemon.karabiner_grabber": .inactive,
            "system/org.pqrs.Karabiner-DriverKit-VirtualHIDDevice-0x10000": .running,
            "system/org.pqrs.service.daemon.Karabiner-VirtualHIDDevice-Daemon-v3": .running
        ]
        for product in ["Karabiner-EventViewer", "Karabiner-Updater", "Karabiner-Elements.Settings", "Karabiner DriverKit VirtualHIDPointing 1.8.0"] {
            let keyboard = KarabinerActivity.virtualKeyboardName(product: product, manufacturer: "pqrs.org")
            try expect(keyboard == nil, "not a virtual keyboard: \(product)")
            let conflict = KarabinerActivity.conflict(virtualKeyboard: .success(keyboard), jobState: { registered[$0] ?? .inactive },
                                                     legacyGrabberRunning: { false }, systemConfigurationExists: { false })
            try expect(conflict == nil, "only idle or auxiliary components")
        }
    }),
    ("Karabiner reports the active virtual keyboard, legacy grabber, or console-connected core", { _ in
        let product = "Karabiner DriverKit VirtualHIDKeyboard 1.8.0"
        try expect(KarabinerActivity.virtualKeyboardName(product: product, manufacturer: "pqrs.org") == product, "genuine virtual keyboard")
        try expect(KarabinerActivity.virtualKeyboardName(product: product, manufacturer: "Other") == nil, "product name by itself is insufficient")
        let virtual = KarabinerActivity.conflict(virtualKeyboard: .success(product), jobState: { _ in .inactive },
                                                legacyGrabberRunning: { false }, systemConfigurationExists: { false })
        try expect(virtual?.contains(product) == true, "names virtual keyboard")
        let grabber = KarabinerActivity.conflict(virtualKeyboard: .success(nil), jobState: { _ in .inactive },
                                                legacyGrabberRunning: { true }, systemConfigurationExists: { false })
        try expect(grabber?.contains("karabiner_grabber") == true, "names running legacy process")
        let running = Set(["system/org.pqrs.service.daemon.Karabiner-Core-Service-v3",
                           "gui/\(getuid())/org.pqrs.service.agent.Karabiner-Console-User-Server-v3"])
        let core = KarabinerActivity.conflict(virtualKeyboard: .success(nil), jobState: { running.contains($0) ? .running : .inactive },
                                             legacyGrabberRunning: { false }, systemConfigurationExists: { false })
        try expect(core?.contains("Karabiner-Core-Service-v3") == true, "names connected v17 core")
    }),
    ("Karabiner core with an unreadable HID registry or system configuration needs verification", { _ in
        let core = "system/org.pqrs.service.daemon.Karabiner-Core-Service"
        let jobState: (String) -> KarabinerActivity.JobState = { $0 == core ? .running : .inactive }
        let unreadable = KarabinerActivity.conflict(virtualKeyboard: .failure(KLFailure("HID denied")), jobState: jobState,
                                                  legacyGrabberRunning: { false }, systemConfigurationExists: { false })
        try expect(unreadable?.contains("Could not verify") == true, "no claim of active remapping without readback")
        let configured = KarabinerActivity.conflict(virtualKeyboard: .success(nil), jobState: jobState,
                                                   legacyGrabberRunning: { false }, systemConfigurationExists: { true })
        try expect(configured?.contains("Karabiner-Core-Service") == true, "core can remap with system configuration")
    }),
    ("Windows mode merges and restores two different device maps", { f in
        try f.options { $0.homeEnd = true }
        _ = try f.controller.select(.windows); try f.mapped()
        try expect(f.backend.devices["101"]?.map[String(0x700000039)] == 0x700000029, "device-specific unrelated key")
        try expect(f.backend.devices["102"]?.map[String(0x700000039)] == 0x7000000E0, "second device-specific key")
        try expect(try f.controller.binding.matches(), "all Home/End keys")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("compact keyboard option never writes existing Home/End file", { f in
        try f.options { $0.homeEnd = false }
        _ = try f.controller.select(.windows); try f.mapped()
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "file untouched")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("absent Home/End file created and removed only when unchanged", { f in
        try Disk.removeOwned(f.paths.bindings); try f.options { $0.homeEnd = true }
        _ = try f.controller.select(.windows); try expect(try f.controller.binding.matches(), "created file")
        _ = try f.controller.select(.off); try expect(try Disk.info(f.paths.bindings) == nil, "owned file removed")
    }),
    ("malformed binding blocks before any HID writes", { f in
        try Disk.atomic(Data("broken plist".utf8), to: f.paths.bindings)
        try f.options { $0.homeEnd = true }
        try fails { _ = try f.controller.select(.windows) }
        try expect(f.backend.calls.isEmpty && f.backend.devices == f.originalDevices, "HID unchanged")
    }),
    ("symlinked KeyBindings directory is refused", { f in
        let link = f.temp.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.paths.bindings.deletingLastPathComponent())
        let binding = BindingFile(path: link.appendingPathComponent("DefaultKeyBinding.dict"))
        try fails { _ = try binding.snapshot() }
    }),
    ("independent Home/End, unrelated bindings and file mode preserved", { f in
        try f.options { $0.homeEnd = true }; _ = try f.controller.select(.windows)
        var entries = try BindingFile.entries(f.controller.binding.snapshot())
        entries["custom-new"] = "new:"; entries["\u{F72B}"] = "userEnd:"
        let new = try BindingFile.encoded(entries, mode: 0o644); try Disk.atomic(new.data!, to: f.paths.bindings, mode: 0o644)
        _ = try f.controller.select(.off)
        let snap = try f.controller.binding.snapshot(), live = try BindingFile.entries(snap)
        try expect(live["custom"] as? String == "keep:" && live["custom-new"] as? String == "new:" && live["\u{F72B}"] as? String == "userEnd:", "independent key merge")
        try expect(snap.mode == 0o644 && live["\u{F729}"] as? String == "scrollToBeginningOfDocument:", "mode and original key")
    }),
    ("independent modifier and unrelated mappings preserved", { f in
        let option = String(0x7000000E2)
        f.backend.devices["101"]?.map[option] = 0x7000000E0
        _ = try f.controller.select(.windows); let source = String(0x7000000E0)
        f.backend.devices["101"]?.map[source] = 0x7000000E4; f.backend.devices["102"]?.map[String(0x70000003A)] = 0x70000003B
        f.backend.devices["101"]?.map[option] = 0x7000000E1
        _ = try f.controller.select(.off)
        try expect(f.backend.devices["101"]?.map[source] == 0x7000000E4 && f.backend.devices["102"]?.map[String(0x70000003A)] == 0x70000003B, "independent maps")
        try expect(f.backend.devices["101"]?.map[option] == 0x7000000E1, "preserve an independent edit to an Option mapping")
    }),
    ("identical pre-existing map/bindings never claimed", { f in
        for id in f.backend.devices.keys { f.backend.devices[id]?.map.merge(modifierMap) { _, new in new } }
        let file = try BindingFile.encoded(homeBindings, mode: 0o640); try Disk.atomic(file.data!, to: f.paths.bindings, mode: 0o640)
        let baseline = f.backend.devices; try f.options { $0.homeEnd = true }; _ = try f.controller.select(.windows)
        try expect(!(try f.controller.state().ownsSettings), "no ownership")
        _ = try f.controller.select(.game)
        try expect(f.backend.devices == baseline && (try f.controller.binding.snapshot()) == file, "external identical values remain")
    }),
    ("non-default GUI modifier overrides and legacy conflicts stop safely", { f in
        f.backend.override = true; try fails { _ = try f.controller.select(.windows) }
        f.backend.override = false; f.backend.conflicts = ["legacy active"]; try fails { _ = try f.controller.select(.game) }
        try expect(f.backend.calls.isEmpty, "no write")
    }),
    ("inactive console prevents transition", { f in
        f.backend.console = false; try fails { _ = try f.controller.select(.windows) }; try expect(f.backend.calls.isEmpty, "no writes")
    }),
    ("Windows→Game→Original restores all resources", { f in
        try f.options { $0.homeEnd = true; $0.airPods = true; $0.awdl = true }
        _ = try f.controller.select(.windows); _ = try f.controller.select(.game)
        try expect(f.backend.devices == f.originalDevices && f.backend.mouse == 1 && f.backend.running == nil && f.backend.awdlValue == false, "Game settings applied")
        try expect(f.backend.audio?.running == true && (try f.controller.binding.snapshot()) == f.originalBinding, "audio and Home/End")
        try expect(f.backend.prefs[PrefKey(domain: .airDrop, scope: .any, key: "DiscoverableMode")] == .text("Off"), "AirDrop off")
        _ = try f.controller.select(.off); try f.original(); try expect(f.backend.audio?.running == false, "audio stopped")
    }),
    ("hotkey returns from Game to Windows", { f in
        try f.options { $0.shortcut = true; $0.homeEnd = true }; _ = try f.controller.select(.windows)
        _ = try f.controller.toggleFromShortcut(); try expect(try f.controller.state().mode == .game, "entered Game")
        _ = try f.controller.toggleFromShortcut(); try expect(try f.controller.state().mode == .windows, "returned Windows")
        try f.mapped(); _ = try f.controller.select(.off); try f.original()
    }),
    ("hotkey returns from Game to Original", { f in
        try f.options { $0.shortcut = true }; _ = try f.controller.toggleFromShortcut(); _ = try f.controller.toggleFromShortcut(); try f.original()
    }),
    ("shortcut never obtains AWDL privilege", { f in
        try f.options { $0.shortcut = true; $0.awdl = true }; _ = try f.controller.toggleFromShortcut()
        try expect(f.backend.awdlValue == true && !f.backend.calls.contains("awdl"), "AWDL untouched")
        _ = try f.controller.toggleFromShortcut(); try f.original()
    }),
    ("privileged AWDL restore through shortcut stops before other changes", { f in
        try f.options { $0.shortcut = true; $0.awdl = true }; _ = try f.controller.select(.game)
        let count = f.backend.calls.count; try fails { _ = try f.controller.toggleFromShortcut() }
        try expect(f.backend.calls.count == count && (try f.controller.state().mode) == .game && f.backend.awdlValue == false, "Game left intact")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("AWDL authorization cancelled on entry leaves ordinary Game active", { f in
        f.backend.cancelAWDL = true; try f.options { $0.awdl = true }; _ = try f.controller.select(.game)
        let state = try f.controller.state()
        try expect(f.backend.awdlValue == true && state.awdl == nil && !state.activeOptions.awdl && f.backend.mouse == 1, "optional AWDL declined")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("AWDL restoration denial retains recovery record", { f in
        try f.options { $0.awdl = true }; _ = try f.controller.select(.game); f.backend.cancelAWDL = true
        try fails { _ = try f.controller.select(.off) }
        try expect(try f.controller.state().phase == .recoveryRequired && f.controller.state().awdl != nil, "recoverable AWDL")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Game restores preference presence, type and host scopes", { f in
        _ = try f.controller.select(.game)
        let key = PrefKey(domain: .dock, scope: .current, key: Domain.dock.keys[0])
        try expect(f.backend.prefs[key] == .integer(0), "existing current-host scope overridden")
        try expect(f.backend.prefs[PrefKey(domain: .dock, scope: .current, key: Domain.dock.keys[1])] == nil, "missing current-host still absent")
        _ = try f.controller.select(.off); try f.original()
        try expect(PrefValue.boolean(true) != PrefValue.integer(1) && PrefValue.integer(1) != PrefValue.real(1), "typed equality")
    }),
    ("independently edited game preference preserved", { f in
        _ = try f.controller.select(.game); let key = PrefKey(domain: .dock, scope: .any, key: Domain.dock.keys[1])
        f.backend.prefs[key] = .integer(13); _ = try f.controller.select(.off)
        try expect(f.backend.prefs[key] == .integer(13), "user edit survives")
    }),
    ("optional unsupported mouse is not changed or guessed", { f in
        f.backend.mouse = nil; _ = try f.controller.select(.game)
        try expect(!((try f.controller.state()).preferences.contains { $0.key.domain == .global }), "mouse prefs unchanged")
        _ = try f.controller.select(.off); try expect(f.backend.mouse == nil, "no live guess")
    }),
    ("mouse baseline retained when preference write alters live setting", { f in
        f.backend.prefChangesMouse = true
        _ = try f.controller.select(.game); try expect(f.backend.mouse == 1, "linear after preference")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("preserve pre-existing live linear mouse while restoring persistent values", { f in
        f.backend.prefChangesMouse = true; f.backend.mouse = 1
        _ = try f.controller.select(.game); _ = try f.controller.select(.off)
        try expect(f.backend.mouse == 1 && f.backend.prefs == f.originalPrefs, "pre-existing linear preserved")
    }),
    ("interrupted mouse preference restore retains the live restoration target", { f in
        f.backend.prefChangesMouse = true; f.backend.mouse = 1
        _ = try f.controller.select(.game); f.backend.failAfter = Domain.global.rawValue
        try fails { _ = try f.controller.select(.off) }
        try expect(try f.controller.state().mouse?.restoreTarget == 1 && f.backend.mouse == 0, "original live goal remains journaled")
        _ = try f.controller.select(.off)
        try expect(f.backend.mouse == 1 && f.backend.prefs == f.originalPrefs, "retry restores exact original live setting")
    }),
    ("unreadable live mouse restoration leaves persistent baseline available", { f in
        _ = try f.controller.select(.game); f.backend.mouse = nil
        try fails { _ = try f.controller.select(.off) }
        try expect(try f.controller.state().preferences.contains { $0.key.domain == .global }, "global value not restored before live value known")
        f.backend.mouse = 1; _ = try f.controller.select(.off); try f.original()
    }),
    ("keyboard failure after write rolls back", { f in
        f.backend.failAfter = "keyboard-102"; try fails { _ = try f.controller.select(.windows) }; try f.original()
    }),
    ("unverified HID write retains owner until verified recovery", { f in
        f.backend.hideAfterKeyboardWrite = true; try fails { _ = try f.controller.select(.windows) }
        try expect(try f.controller.state().phase == .recoveryRequired && !f.controller.state().keyboards.isEmpty, "journal retained")
        f.backend.keyboardReadDenied = false; _ = try f.controller.select(.off); try f.original()
    }),
    ("game failure after preference write rolls back", { f in
        f.backend.failAfter = Domain.dock.rawValue; try fails { _ = try f.controller.select(.game) }; try f.original()
    }),
    ("refresh failure restores previous defaults and refreshes again", { f in
        f.backend.failAfter = "refresh-\(Domain.airDrop.rawValue)"; try fails { _ = try f.controller.select(.game) }; try f.original()
    }),
    ("Preset-GL applies on connection and reconnection with login startup off", { f in
        try f.options { $0.homeEnd = false }
        let applied = try f.controller.select(.windows)
        try expect(applied.needsKeyboardAgent && !applied.options.automatic, "active mappings start the session helper")
        let builtIn = f.backend.devices
        f.backend.calls = []
        let map = [String(0x700000039): UInt64(0x70000003A)]
        let first = Keyboard(id: "203", name: "External keyboard", map: map, builtIn: false)
        f.backend.devices[first.id] = first
        _ = try f.controller.resume(origin: .login)
        try expect(f.backend.devices[first.id] == first, "login startup stays off")
        _ = try f.controller.resume(origin: .device); try f.mapped()
        try expect(f.backend.devices[first.id]?.map[String(0x7000000E0)] == 0x7000000E3, "physical Ctrl emits Command")
        try expect(f.backend.devices[first.id]?.map[String(0x7000000E3)] == 0x7000000E2, "physical Win emits Option")

        f.backend.devices.removeValue(forKey: first.id)
        _ = try f.controller.resume(origin: .device)
        try expect(f.backend.devices == builtIn, "disconnect leaves built-in mappings intact")
        let fresh = Keyboard(id: "204", name: first.name, map: map, builtIn: false)
        f.backend.devices[fresh.id] = fresh
        let reconnected = try f.controller.resume(origin: .device)
        try f.mapped()
        try expect(reconnected.mode == .windows && f.backend.calls == ["keyboard-203", "keyboard-204"],
                   "only the new keyboard services were mapped and the slot stayed selected")
        _ = try f.controller.select(.off)
        let restored = try f.controller.resume(origin: .device)
        try expect(!restored.needsKeyboardAgent && f.backend.devices[fresh.id] == fresh, "Original restores the new service baseline")
        try expect(f.backend.devices.filter { $0.key != fresh.id } == f.originalDevices, "Original restores built-in baselines")
    }),
    ("stale worker reports cannot suppress reconnect support when the PID is reused", { f in
        var report = AgentReport()
        report.pid = getppid()
        try Disk.atomic(Data(), to: f.paths.agentLock)
        try Disk.atomic(Store.canonical(report), to: f.paths.agentStatus)
        try expect(AgentReport.current(in: f.paths) == nil, "a live unrelated process cannot be the keyboard helper")
    }),
    ("updates replace older keyboard workers even with the same protocol", { _ in
        var report = AgentReport()
        report.bundleBuild = 111
        report.startedAtLogin = true
        try expect(report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 112, startedAtLogin: false), "older login build")
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 111, startedAtLogin: false), "same build")
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 110, startedAtLogin: true), "newer worker survives")
        report.bundleBuild = nil
        let decoded = try JSONDecoder().decode(AgentReport.self, from: JSONEncoder().encode(report))
        try expect(decoded.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 112, startedAtLogin: false), "previous reports still decode")
    }),
    ("the login agent can take over from a same-build session agent", { _ in
        var report = AgentReport()
        report.bundleBuild = 117
        try expect(report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 117, startedAtLogin: true), "login takes the active session's lock")
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 117, startedAtLogin: false), "a second session worker exits")
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion - 1, bundleBuild: 117, startedAtLogin: true), "an older protocol cannot take over")
        report.startedAtLogin = true
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 117, startedAtLogin: true), "a second login worker exits")
        try expect(!report.needsReplacement(protocolVersion: agentProtocolVersion, bundleBuild: 117, startedAtLogin: false), "opening the app keeps the login worker")
    }),
    ("an active preset can wait for the first keyboard and catch up after fast user switching", { f in
        f.backend.devices = [:]
        try f.options { $0.homeEnd = false }
        let waiting = try f.controller.select(.windows)
        try expect(waiting.phase == .stable && waiting.needsKeyboardAgent && waiting.keyboards.isEmpty, "wait for a keyboard")
        _ = try f.controller.resume(origin: .device)
        f.backend.devices = f.originalDevices
        _ = try f.controller.resume(origin: .sessionActivation); try f.mapped()
        let applied = try f.controller.state()
        let mapped = f.backend.devices
        f.backend.devices = [:]
        let disconnected = try f.controller.resume(origin: .device)
        try expect(disconnected == applied, "last keyboard removal retains baselines and has no spurious error")
        f.backend.devices = mapped
        _ = try f.controller.select(.off); try f.original()
    }),
    ("model-only preset ignores other keyboards without rewriting its journal", { f in
        try f.options { $0.presetA = KeyboardPreset(overrides: ["1:2": KeyboardOverride(name: "Target", keys: [.home: .end])]) }
        let applied = try f.controller.select(.presetA)
        let unchanged = try f.controller.resume(origin: .device)
        try expect(unchanged == applied && f.backend.calls.isEmpty, "unmatched keyboards are not pending acquisitions")
        f.backend.devices["203"] = Keyboard(id: "203", name: "Target", map: [:], modelID: "1:2")
        f.backend.override = true
        _ = try f.controller.resume(origin: .device)
        try expect(f.backend.devices["203"]?.map[String(0x70000004A)] == 0x70000004D, "Home/End override applies with independent modifier preferences")
    }),
    ("removing a keyboard between enumeration and write keeps the remaining preset active", { f in
        _ = try f.controller.select(.windows)
        let previous = f.backend.devices
        f.backend.devices["203"] = Keyboard(id: "203", name: "Detaching", map: [:])
        f.backend.devices["204"] = Keyboard(id: "204", name: "Remaining", map: [:])
        f.backend.beforeKeyboardWrite = { id in f.backend.devices.removeValue(forKey: id) }
        let refreshed = try f.controller.resume(origin: .device)
        try expect(refreshed.phase == .stable && refreshed.error == nil && !refreshed.observed.contains { $0.id == "203" }, "vanished service is retired")
        try f.mapped()
        try expect(f.backend.devices.filter { $0.key != "204" } == previous, "existing service baselines stay intact")
        f.backend.beforeKeyboardWrite = { id in f.backend.devices.removeValue(forKey: id) }
        _ = try f.controller.select(.off); try f.original()
    }),
    ("failed compare before a reconnect write cannot claim an independent equal destination", { f in
        _ = try f.controller.select(.windows)
        let source = String(PresetKey.control.usages[0]), destination = PresetKey.command.usages[0]
        f.backend.devices["203"] = Keyboard(id: "203", name: "Changed", map: [:])
        f.backend.devices["204"] = Keyboard(id: "204", name: "Other", map: [:])
        f.backend.beforeKeyboardWrite = { id in f.backend.devices[id]?.map[source] = destination }
        try fails { _ = try f.controller.resume(origin: .device) }
        let interrupted = try f.controller.state()
        try expect(interrupted.phase == .stable && interrupted.mode == .windows && !interrupted.observed.contains { $0.id == "203" }, "rejected write has no owner")
        try expect(f.backend.devices["204"]?.map[source] == destination, "other new service is mapped")
        _ = try f.controller.resume(origin: .device); try f.mapped()
        _ = try f.controller.select(.off)
        try expect(f.backend.devices["203"]?.map == [source: destination], "Original preserves the competing edit")
    }),
    ("unverified writes during reconnect retain baselines for explicit recovery", { f in
        _ = try f.controller.select(.windows)
        let fresh = Keyboard(id: "203", name: "Unverified", map: [:])
        f.backend.devices[fresh.id] = fresh
        f.backend.hideAfterKeyboardWrite = true
        try fails { _ = try f.controller.resume(origin: .device) }
        let state = try f.controller.state()
        try expect(state.phase == .recoveryRequired && state.keyboards.contains { $0.identity.id == fresh.id }, "unverified write retains recovery journal")
        f.backend.keyboardReadDenied = false
        _ = try f.controller.select(.off)
        try expect(f.backend.devices[fresh.id] == fresh, "restoration uses the new keyboard's original map")
    }),
    ("a device refresh does not override user edits on observed devices", { f in
        _ = try f.controller.select(.windows)
        let source = String(0x7000000E0); f.backend.devices["101"]?.map[source] = 0x7000000E4
        _ = try f.controller.resume(origin: .device); try expect(f.backend.devices["101"]?.map[source] == 0x7000000E4, "automatic refresh preserves external edit")
        _ = try f.controller.select(.windows); try f.mapped(); _ = try f.controller.select(.off)
        try expect(f.backend.devices["101"]?.map[source] == 0x7000000E4, "explicit reapply adopts new baseline")
    }),
    ("new boot cannot restore a stale registry-ID mapping", { f in
        try f.options { $0.automatic = true }; _ = try f.controller.select(.windows)
        f.backend.boot = "boot-B"
        f.backend.devices = ["101": Keyboard(id: "101", name: "New service", map: [:])]
        _ = try f.controller.resume(origin: .login); try f.mapped()
        _ = try f.controller.select(.off); try expect(f.backend.devices["101"]?.map == [:], "fresh boot original baseline")
    }),
    ("no visible keyboard service retains current-boot record", { f in
        _ = try f.controller.select(.windows); let live = f.backend.devices
        f.backend.devices = [:]; try fails { _ = try f.controller.select(.off) }
        try expect(try !f.controller.state().keyboards.isEmpty, "journal retained")
        f.backend.devices = live; _ = try f.controller.select(.off); try f.original()
    }),
    ("Game stays selected after login and rehydrates volatile resources", { f in
        try f.options { $0.automatic = true; $0.airPods = true }; _ = try f.controller.select(.game)
        f.backend.boot = "boot-B"; f.backend.mouse = 0; f.backend.running = "/Applications/Magnet.app"; f.backend.audio?.running = false
        _ = try f.controller.resume(origin: .login)
        try expect(try f.controller.state().mode == .game, "persisted Game")
        try expect(f.backend.mouse == 1 && f.backend.running == nil && f.backend.audio?.running == true, "Game rehydrated")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Game login never forcibly re-disables reactivated AWDL", { f in
        try f.options { $0.automatic = true; $0.awdl = true }; _ = try f.controller.select(.game)
        f.backend.boot = "boot-B"; f.backend.awdlValue = true; _ = try f.controller.resume(origin: .login)
        try expect(f.backend.awdlValue == true, "no unattended admin action")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Game login does not reassert a separately edited mouse preference", { f in
        try f.options { $0.automatic = true }; _ = try f.controller.select(.game)
        f.backend.boot = "boot-B"; f.backend.mouse = 0
        let key = PrefKey(domain: .global, scope: .current, key: "com.apple.mouse.linear")
        f.backend.prefs[key] = .boolean(false); _ = try f.controller.resume(origin: .login)
        try expect(f.backend.mouse == 0 && f.backend.prefs[key] == .boolean(false), "independent preference and live mouse unchanged")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("new preferences do not unexpectedly modify active mode", { f in
        try f.options { $0.homeEnd = false }
        _ = try f.controller.select(.windows); try f.options { $0.homeEnd = true }
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "option saved without hidden change")
        _ = try f.controller.select(.windows); try expect(try f.controller.binding.matches(), "reselection applies option")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("main Home/End switch in Original saves option without touching bindings or HID", { f in
        _ = try f.controller.setHomeEnd(false)
        try expect(try !f.controller.state().options.homeEnd, "compact option saved")
        try expect(try f.controller.binding.snapshot() == f.originalBinding && f.backend.calls.isEmpty, "no system changes")
        _ = try f.controller.setHomeEnd(true); try f.original()
    }),
    ("main Home/End switch changes only the bindings during Windows", { f in
        _ = try f.controller.select(.windows); let keys = f.backend.devices, count = f.backend.calls.count
        _ = try f.controller.setHomeEnd(false)
        try expect(try !f.controller.state().activeOptions.homeEnd, "disabled immediately")
        try expect(try f.controller.binding.snapshot() == f.originalBinding, "original binding restored")
        try expect(f.backend.devices == keys && f.backend.calls.count == count, "HID not reapplied")
        _ = try f.controller.setHomeEnd(true)
        try expect(try f.controller.binding.matches(), "enabled immediately")
        try expect(f.backend.devices == keys && f.backend.calls.count == count, "no unrelated operation")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("Settings save preserves Home/End when its draft is stale", { f in
        let draft = try f.controller.state().options
        _ = try f.controller.setHomeEnd(false)
        var updated = draft; updated.automatic = true
        let state = try f.controller.updateOptions(updated, editedFrom: draft)
        try expect(!state.options.homeEnd && state.options.automatic, "latest switch plus settings change")
        try f.original()
    }),
    ("main Home/End switch rejects malformed bindings without disrupting active modifier map", { f in
        try f.options { $0.homeEnd = false }; _ = try f.controller.select(.windows)
        let keys = f.backend.devices, count = f.backend.calls.count
        try Disk.atomic(Data("invalid".utf8), to: f.paths.bindings)
        try fails { _ = try f.controller.setHomeEnd(true) }
        try expect(try f.controller.state().mode == .windows && f.controller.state().phase == .stable, "Windows retained")
        try expect(f.backend.devices == keys && f.backend.calls.count == count, "modifier settings preserved")
    }),
    ("untouched draft installation migrates the default without changing settings", { f in
        try f.controller.store.withLock {
            var old = try f.controller.store.load(); old.options.homeEnd = false
            let data = try Store.envelope(old)
            try Disk.atomic(data, to: f.paths.state); try Disk.atomic(data, to: f.paths.mirror)
        }
        let state = try f.controller.state(create: true)
        try expect(state.options.homeEnd && state.revision == 2, "migrated untouched old default")
        try expect(f.backend.calls.isEmpty && (try f.controller.binding.snapshot()) == f.originalBinding, "no live writes")
    }),
    ("previous explicit opt-out is retained", { f in
        _ = try f.controller.setHomeEnd(false)
        try expect(try !f.controller.state(create: true).options.homeEnd, "saved user preference is preserved")
    }),
    ("one damaged state copy recovered from mirror", { f in
        _ = try f.controller.select(.windows); try Disk.atomic(Data("broken".utf8), to: f.paths.state)
        try expect(try f.controller.state().mode == .windows, "mirror recovered")
        _ = try f.controller.select(.off); try f.original()
    }),
    ("two damaged state copies fail closed", { f in
        _ = try f.controller.select(.windows); let count = f.backend.calls.count
        try Disk.atomic(Data("broken".utf8), to: f.paths.state); try Disk.atomic(Data("broken".utf8), to: f.paths.mirror)
        try fails { _ = try f.controller.select(.off) }; try expect(f.backend.calls.count == count, "no guessed write")
    }),
    ("payload checksum validates the stored bytes independent of re-encoding", { f in
        let journal = try f.controller.state()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted]
        let alternative = try encoder.encode(journal)
        let wrapped = try Store.canonical(Envelope(payload: alternative, sha256: Store.digest(alternative)))
        try Disk.atomic(wrapped, to: f.paths.state); try Disk.atomic(wrapped, to: f.paths.mirror)
        try expect(try f.controller.state() == journal, "raw checksum survives JSON formatting change")
    }),
    ("lost journal with marker cannot initialize over owned settings", { f in
        _ = try f.controller.select(.windows); let count = f.backend.calls.count
        try Disk.removeOwned(f.paths.state); try Disk.removeOwned(f.paths.mirror)
        try fails { _ = try f.controller.state(create: true) }; try expect(f.backend.calls.count == count, "no overwrite")
    }),
    ("interrupted phase automatic recovery is Off, not guessed target", { f in
        try f.options { $0.automatic = true }; _ = try f.controller.select(.windows)
        try f.controller.store.withLock { var state = try f.controller.store.load(); state.phase = .entering; try f.controller.store.save(&state) }
        _ = try f.controller.resume(origin: .login); try f.original()
    }),
    ("without the login option no login reapplication", { f in
        _ = try f.controller.select(.windows); let calls = f.backend.calls.count
        f.backend.devices["101"]?.map = [:]; _ = try f.controller.resume(origin: .login)
        try expect(f.backend.calls.count == calls && f.backend.devices["101"]?.map == [:], "no automatic writes")
    }),
    ("prepare removal restores and disables queued shortcuts atomically", { f in
        try f.options { $0.automatic = true; $0.shortcut = true; $0.homeEnd = true }
        _ = try f.controller.select(.windows); _ = try f.controller.restoreForRemoval(); try f.original()
        try expect(try !f.controller.state().options.needsAgent, "agent options disabled")
        let count = f.backend.calls.count; try fails { _ = try f.controller.toggleFromShortcut() }
        _ = try f.controller.resume(origin: .login); try expect(f.backend.calls.count == count, "queued helper cannot re-enter mode")
    })
]

var passed = 0, failed = 0
for (name, test) in cases {
    do { let fixture = try Fixture(); try test(fixture); print("PASS  \(name)"); passed += 1 }
    catch { print("FAIL  \(name)\n      \(error.localizedDescription)"); failed += 1 }
}
print("\(passed)/\(cases.count) passed; \(failed) failed")
exit(failed == 0 ? 0 : 1)
