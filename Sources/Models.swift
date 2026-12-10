import Foundation
import CoreFoundation

let appName = "Keymap Like Windows"
let agentPlistName = "com.giyeoklee.keymaplikewindows.agent.plist"
let agentLabel = "com.giyeoklee.keymaplikewindows.agent"
let stateChanged = Notification.Name("com.giyeoklee.keymaplikewindows.state-changed.\(getuid())")
let sessionAgentArgument = "--session-agent"
let loginAgentArgument = "--login-agent"
let agentProtocolVersion = 8
let appBundleBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)

enum Mode: String, Codable, CaseIterable {
    // Keep the journal's existing identifiers when displaying the two slots.
    case off, windows = "on", presetA = "preset-a", game
    var isPreset: Bool { self == .windows || self == .presetA }
    var slotLetter: String { self == .windows ? "A" : "B" }
    var title: String {
        switch self {
        case .off: return "Return to original"
        case .windows, .presetA: return "Slot \(slotLetter)"
        case .game: return "Game"
        }
    }
}
enum Phase: String, Codable { case stable, entering, restoring, recoveryRequired = "recovery_required" }
enum Origin { case app, shortcut, login, sessionActivation, device }

struct KLFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

typealias KeyMap = [String: UInt64]
let modifierMap: KeyMap = [
    String(0x7000000E0): 0x7000000E3, String(0x7000000E3): 0x7000000E0,
    String(0x7000000E4): 0x7000000E7, String(0x7000000E7): 0x7000000E4
]
let optionKeyUsages: [UInt64] = [0x7000000E2, 0x7000000E6]

// On a PC layout, left GUI is between Ctrl and Alt. Put Option there and
// Control next to Space, as on the Mac layout after the Ctrl/Cmd exchange.
private let pcWindowsModifierMap = modifierMap.merging([
    String(0x7000000E3): 0x7000000E2, String(0x7000000E2): 0x7000000E0
]) { _, deviceValue in deviceValue }

// Keep the earlier cycle to read and restore existing recovery journals.
let legacyModifierMap: KeyMap = [
    String(0x7000000E0): 0x7000000E3, String(0x7000000E3): 0x7000000E2,
    String(0x7000000E2): 0x7000000E0, String(0x7000000E4): 0x7000000E7,
    String(0x7000000E7): 0x7000000E6, String(0x7000000E6): 0x7000000E4
]

private func matchesModifiers(_ map: KeyMap, expected: KeyMap) -> Bool {
    expected.allSatisfy { map[$0.key] == $0.value } && optionKeyUsages.allSatisfy { usage in
        let source = String(usage)
        return (map[source] ?? usage) == (expected[source] ?? usage)
    }
}

// Keep the eight previously verified bindings. Command equivalents are added
// because the physical Ctrl key emits logical Command in Windows mode.
let homeBindings: [String: String] = [
    "\u{F729}": "moveToLeftEndOfLine:", "\u{F72B}": "moveToRightEndOfLine:",
    "$\u{F729}": "moveToLeftEndOfLineAndModifySelection:", "$\u{F72B}": "moveToRightEndOfLineAndModifySelection:",
    "^\u{F729}": "moveToBeginningOfDocument:", "^\u{F72B}": "moveToEndOfDocument:",
    "^$\u{F729}": "moveToBeginningOfDocumentAndModifySelection:", "^$\u{F72B}": "moveToEndOfDocumentAndModifySelection:",
    "@\u{F729}": "moveToBeginningOfDocument:", "@\u{F72B}": "moveToEndOfDocument:",
    "@$\u{F729}": "moveToBeginningOfDocumentAndModifySelection:", "@$\u{F72B}": "moveToEndOfDocumentAndModifySelection:"
]

struct Options: Codable, Equatable {
    var homeEnd = true
    var automatic = false
    var shortcut = false
    var airPods = false
    var awdl = false
    var externalKeyboardOrder: ExternalKeyboardOrder? = nil
    var slackHomeEnd: Bool? = nil
    var glOverrides: [String: KeyboardOverride]? = nil
    var presetA: KeyboardPreset? = nil
    var slotALayout: ModifierPermutation? = nil
    var keyboardOrder: ExternalKeyboardOrder { externalKeyboardOrder ?? .pc }
    var needsAgent: Bool { automatic || shortcut || slackHomeEnd == true }

    func preset(for mode: Mode) -> KeyboardPreset {
        if mode == .presetA { return presetA ?? KeyboardPreset() }
        return KeyboardPreset(order: slotALayout == nil ? keyboardOrder : nil, homeEnd: homeEnd,
                              overrides: glOverrides ?? [:], modifierPermutation: slotALayout)
    }

    mutating func setPreset(_ value: KeyboardPreset, for mode: Mode) {
        if mode == .presetA { presetA = value }
        else {
            if let order = value.order { externalKeyboardOrder = order }
            homeEnd = value.homeEnd
            glOverrides = value.overrides.isEmpty ? nil : value.overrides
            slotALayout = value.modifierPermutation
        }
    }
}

enum PresetKey: String, Codable, CaseIterable, Hashable {
    case control = "Control", option = "Option", command = "Command", home = "Home", end = "End"

    var usages: [UInt64] {
        switch self {
        case .control: return [0x7000000E0, 0x7000000E4]
        case .option: return optionKeyUsages
        case .command: return [0x7000000E3, 0x7000000E7]
        case .home: return [0x70000004A]
        case .end: return [0x70000004D]
        }
    }

    var destinations: [Self] { usages.count == 2 ? [.control, .option, .command] : [.home, .end] }
    static func permits(_ source: String, _ destination: UInt64) -> Bool {
        guard let usage = UInt64(source) else { return false }
        return allCases.contains { key in
            guard let side = key.usages.firstIndex(of: usage) else { return false }
            return key.destinations.contains { $0.usages[side] == destination }
        }
    }
}

struct KeyboardOverride: Codable, Equatable {
    var name: String
    var keys: [PresetKey: PresetKey] = [:]
    var externalOrder: ExternalKeyboardOrder?

    var isEmpty: Bool { keys.isEmpty && externalOrder == nil }
}

enum PresetLayout: Equatable {
    case unassigned
    case automatic(ExternalKeyboardOrder)
    case permutation(ModifierPermutation)
}

struct KeyboardPreset: Codable, Equatable {
    var order: ExternalKeyboardOrder?
    var homeEnd = false
    var overrides: [String: KeyboardOverride] = [:]
    var modifierPermutation: ModifierPermutation? = nil

    var hasBaseModifiers: Bool { order != nil || modifierPermutation != nil }
    var hasModifierAssignments: Bool {
        hasBaseModifiers || overrides.values.contains { value in
            value.keys.keys.contains { $0 == .control || $0 == .option || $0 == .command }
        }
    }
    var hasKeyboardMappings: Bool { hasBaseModifiers || overrides.values.contains { !$0.keys.isEmpty } }
    var isConfigured: Bool { hasKeyboardMappings || homeEnd }

    var layout: PresetLayout {
        get {
            if let modifierPermutation { return .permutation(modifierPermutation) }
            if let order { return .automatic(order) }
            return .unassigned
        }
        set {
            order = nil
            modifierPermutation = nil
            switch newValue {
            case .unassigned: break
            case .automatic(let keyboardOrder): order = keyboardOrder
            case .permutation(let permutation): modifierPermutation = permutation
            }
        }
    }
}

enum ModifierPermutation: String, Codable, CaseIterable {
    case identity, swapControlOption, swapControlCommand, swapOptionCommand, forwardCycle, reverseCycle

    private static let inputs: [PresetKey] = [.control, .option, .command]

    private var outputs: [PresetKey] {
        switch self {
        case .identity: return Self.inputs
        case .swapControlOption: return [.option, .control, .command]
        case .swapControlCommand: return [.command, .option, .control]
        case .swapOptionCommand: return [.control, .command, .option]
        case .forwardCycle: return [.option, .command, .control]
        case .reverseCycle: return [.command, .control, .option]
        }
    }

    func output(for input: PresetKey) -> PresetKey {
        guard let index = Self.inputs.firstIndex(of: input) else { return input }
        return outputs[index]
    }

    var mapping: KeyMap {
        var result: KeyMap = [:]
        for (input, output) in zip(Self.inputs, outputs) {
            for (source, destination) in zip(input.usages, output.usages) { result[String(source)] = destination }
        }
        return result
    }
}

enum ExternalKeyboardOrder: String, Codable, CaseIterable {
    case pc, mac

    var title: String {
        self == .pc ? "Ctrl · Win · Alt" : "Ctrl · Option · Cmd"
    }

    var glModifiers: KeyMap { self == .pc ? pcWindowsModifierMap : modifierMap }

    func glOutput(for input: PresetKey, right: Bool = false) -> PresetKey {
        let side = right ? input.usages.count - 1 : 0
        guard let target = glModifiers[String(input.usages[side])] else { return input }
        return input.destinations.first { $0.usages[side] == target } ?? input
    }
}

enum SlackHomeEndStatus: String, Codable {
    case off, ready, active, accessibility, inputMonitoring, unavailable

    var detail: String {
        switch self {
        case .off: return "Available when a preset uses Home / End."
        case .ready: return "Waiting for an active text editor."
        case .active: return "Ready in editable text."
        case .accessibility: return "Allow Accessibility for Keymap Like Windows."
        case .inputMonitoring: return "Allow Input Monitoring for Keymap Like Windows."
        case .unavailable: return "Could not start live Home / End."
        }
    }
}

struct AgentReport: Codable {
    var pid: Int32 = getpid()
    var registered = false
    var message = "Starting"
    var watcher = false
    var updated = Date().timeIntervalSince1970
    var lastError: String?
    var slackHomeEnd: SlackHomeEndStatus = .off
    var protocolVersion = agentProtocolVersion
    var bundleBuild = appBundleBuild
    var startedAtLogin = false

    static func current(in paths: Paths) -> Self? {
        guard let report = running(in: paths), report.protocolVersion == agentProtocolVersion,
              report.bundleBuild == appBundleBuild else { return nil }
        return report
    }

    func needsReplacement(protocolVersion: Int, bundleBuild: Int?, startedAtLogin: Bool) -> Bool {
        if self.protocolVersion != protocolVersion { return self.protocolVersion < protocolVersion }
        guard let bundleBuild else { return false }
        let runningBuild = self.bundleBuild ?? 0
        if runningBuild != bundleBuild { return runningBuild < bundleBuild }
        return startedAtLogin && !self.startedAtLogin
    }

    static func running(in paths: Paths) -> Self? {
        guard let (bytes, _) = try? Disk.read(paths.agentStatus, maximum: 64 * 1024),
              let report = try? JSONDecoder().decode(Self.self, from: bytes),
              report.pid > 0,
              KLProcessHasKeyboardAgentLock(report.pid, paths.agentLock.path) else { return nil }
        return report
    }
}

struct Keyboard: Codable, Equatable {
    var id: String
    var name: String
    var map: KeyMap
    var builtIn: Bool? = nil
    var modelID: String? = nil
    // Some MacBook keyboards publish zero vendor and product IDs.
    var overrideID: String? { modelID ?? (builtIn == true ? "built-in" : nil) }

    func glOrder(for preset: KeyboardPreset) -> ExternalKeyboardOrder? {
        guard case .automatic(let defaultOrder) = preset.layout else { return nil }
        if builtIn == true { return .mac }
        return overrideID.flatMap { preset.overrides[$0]?.externalOrder } ?? defaultOrder
    }

    func assignments(for preset: KeyboardPreset) -> KeyMap {
        var result = preset.modifierPermutation?.mapping ?? [:]
        if let order = glOrder(for: preset) {
            result = order.glModifiers
            for usage in optionKeyUsages where result[String(usage)] == nil { result[String(usage)] = usage }
        }
        if let overrideID, let override = preset.overrides[overrideID] {
            for (key, output) in override.keys where key.destinations.contains(output) {
                for (source, destination) in zip(key.usages, output.usages) { result[String(source)] = destination }
            }
        }
        return result
    }

    func matches(_ preset: KeyboardPreset) -> Bool {
        assignments(for: preset).allSatisfy { (map[$0.key] ?? UInt64($0.key)) == $0.value }
    }

    func windowsModifiers(externalOrder: ExternalKeyboardOrder) -> KeyMap {
        (builtIn == true ? .mac : externalOrder).glModifiers
    }

    func matchesWindowsModifiers(externalOrder: ExternalKeyboardOrder) -> Bool {
        matchesModifiers(map, expected: windowsModifiers(externalOrder: externalOrder))
    }
    var hasKnownWindowsModifiers: Bool {
        [modifierMap, pcWindowsModifierMap, legacyModifierMap].contains { matchesModifiers(map, expected: $0) }
    }
}

enum GameShortcutChord: CaseIterable {
    case controlOption, commandOption, commandControl

    private var keys: Set<PresetKey> {
        switch self {
        case .controlOption: return [.control, .option]
        case .commandOption: return [.command, .option]
        case .commandControl: return [.command, .control]
        }
    }

    static func detect(in keyboards: [Keyboard], preset: KeyboardPreset? = nil) -> Self? {
        var common: Self?
        for keyboard in keyboards {
            let physicalG: UInt64 = 0x70000000A
            guard (keyboard.map[String(physicalG)] ?? physicalG) == physicalG else { return nil }

            // Adaptive GL uses the middle physical modifier on the left of a PC
            // keyboard, and right Alt on its right side. Fixed layouts always
            // use the physical Option/Alt keys on both sides.
            var partners = PresetKey.option.usages
            if let preset, keyboard.glOrder(for: preset) == .pc {
                partners[0] = PresetKey.command.usages[0]
            }
            func commonOutput(for sources: [UInt64]) -> PresetKey? {
                let outputs = sources.map { keyboard.map[String($0)] ?? $0 }
                return [PresetKey.control, .option, .command].first { key in
                    outputs.allSatisfy { key.usages.contains($0) }
                }
            }
            guard let first = commonOutput(for: PresetKey.control.usages),
                  let second = commonOutput(for: partners),
                  let chord = allCases.first(where: { $0.keys == [first, second] }),
                  common == nil || common == chord else { return nil }
            common = chord
        }
        return common
    }
}

struct KeyboardIdentity: Codable, Equatable, Hashable {
    let boot: String
    let id: String
}
struct KeyboardOwner: Codable, Equatable {
    let identity: KeyboardIdentity
    let before: KeyMap // absent key means it did not exist before our write
    let after: KeyMap  // values written by this app
    var cleared: [String]? = nil // owned sources removed to expose their native behavior

    var sources: Set<String> { Set(after.keys).union(cleared ?? []) }
}

// Retain raw plist bytes and permissions for an exact restore; use key-level
// ownership if the user edits the file while Windows mode is active.
struct BindingSnapshot: Codable, Equatable {
    let data: Data?
    let mode: UInt16?
    static let absent = BindingSnapshot(data: nil, mode: nil)
    var present: Bool { data != nil }
}
struct BindingOwner: Codable, Equatable {
    let before: BindingSnapshot
    let after: BindingSnapshot
    let keys: [String]
}

enum Domain: String, Codable, CaseIterable {
    case global, dock = "com.apple.dock", airDrop = "com.apple.sharingd"
    var keys: [String] {
        switch self {
        case .global: return ["com.apple.mouse.linear"]
        case .airDrop: return ["DiscoverableMode"]
        case .dock: return ["tl", "tr", "bl", "br"].flatMap { corner in
            ["wvous-\(corner)-corner", "wvous-\(corner)-modifier"]
        }
        }
    }
    var wanted: PrefValue {
        switch self { case .global: return .boolean(true); case .dock: return .integer(0); case .airDrop: return .text("Off") }
    }
}
enum HostScope: String, Codable, CaseIterable { case any, current }

struct SavedModifierMapping: Codable, Equatable {
    static let prefix = "com.apple.keyboard.modifiermapping."
    let scope: HostScope
    let key: String
    let data: Data
    let forced: Bool

    init(scope: HostScope, key: String, value: Any, forced: Bool) throws {
        self.scope = scope
        self.key = key
        self.data = try PropertyListSerialization.data(fromPropertyList: [value], format: .binary, options: 0)
        self.forced = forced
    }

    var value: Any? {
        let wrapper = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any]
        return wrapper?.first
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.scope == rhs.scope, lhs.key == rhs.key, lhs.forced == rhs.forced else { return false }
        return lhs.data == rhs.data || (lhs.value as? NSObject)?.isEqual(rhs.value) == true
    }
}

struct KeyboardResetReview: Codable, Equatable {
    let boot: String
    let keyboards: [Keyboard]
    let modifiers: [SavedModifierMapping]
    let bindings: BindingSnapshot
    let blockers: [String]
    // nil means Quartz could not enumerate apps with active keyboard handlers.
    let keyboardHandlers: [String]?

    var hasChanges: Bool {
        keyboards.contains { !$0.map.isEmpty } || !modifiers.isEmpty || bindings.present
    }
}

struct KeyboardResetBackup: Codable {
    let version: Int
    let created: Date
    let before: KeyboardResetReview
}

enum PrefValue: Codable, Equatable {
    case boolean(Bool), integer(Int64), real(Double), text(String)
    init(_ object: Any) throws {
        if let s = object as? String { self = .text(s); return }
        guard let n = object as? NSNumber else { throw KLFailure("Unexpected preference value type.") }
        if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .boolean(n.boolValue) }
        else if ["f", "d"].contains(String(cString: n.objCType)) {
            guard n.doubleValue.isFinite else { throw KLFailure("Invalid numeric preference.") }
            self = .real(n.doubleValue)
        } else { self = .integer(n.int64Value) }
    }
    var object: CFPropertyList {
        switch self {
        case .boolean(let value): return NSNumber(value: value)
        case .integer(let value): return NSNumber(value: value)
        case .real(let value): return NSNumber(value: value)
        case .text(let value): return value as NSString
        }
    }
    func valid(for domain: Domain) -> Bool {
        switch (domain, self) {
        case (.airDrop, .text): return true
        case (.global, .boolean), (.global, .integer), (.dock, .boolean), (.dock, .integer): return true
        case (.global, .real(let n)), (.dock, .real(let n)): return n.isFinite
        default: return false
        }
    }
}
struct PrefKey: Hashable, Codable {
    let domain: Domain
    let scope: HostScope
    let key: String
}
struct PrefOwner: Codable, Equatable {
    let key: PrefKey
    let before: PrefValue?
    let after: PrefValue
}
struct PrefUpdate {
    let key: PrefKey
    let expected: PrefValue?
    let value: PrefValue?
}
struct MouseOwner: Codable, Equatable {
    let before: Int
    let after: Int
    // Captured before restoring a preference that can alter the live mouse
    // value. A crash between preference and live restoration cannot lose it.
    var restoreTarget: Int? = nil
}
struct MagnetOwner: Codable, Equatable { let path: String }
struct AWDLOwner: Codable, Equatable { let before: Bool; let after: Bool }
struct AudioOwner: Codable, Equatable { let token: String }

struct Journal: Codable, Equatable {
    var schema = 2
    var installation: String
    var revision: UInt64 = 0
    var mode: Mode = .off
    var phase: Phase = .stable
    var returnMode: Mode = .off
    var options = Options()
    var activeOptions = Options(homeEnd: false)
    var observed: [KeyboardIdentity] = []
    var keyboards: [KeyboardOwner] = []
    var binding: BindingOwner?
    var preferences: [PrefOwner] = []
    var mouse: MouseOwner?
    var magnet: MagnetOwner?
    var awdl: AWDLOwner?
    var audio: AudioOwner?
    var gameBoot: String?
    var notes: [String] = []
    var error: String?

    var ownsSettings: Bool {
        !keyboards.isEmpty || binding != nil || !preferences.isEmpty || mouse != nil || magnet != nil || awdl != nil || audio != nil
    }
    var allowsKeyboardReset: Bool { mode == .off && phase == .stable && !ownsSettings }
    var audioToken: String? { audio?.token }
    var wantsLiveHomeEnd: Bool {
        phase == .stable && mode.isPreset && activeOptions.preset(for: mode).homeEnd && options.slackHomeEnd == true
    }
    var wantsKeyboardReconnect: Bool { mode.isPreset && activeOptions.preset(for: mode).hasKeyboardMappings }
    var needsKeyboardAgent: Bool { options.automatic || options.shortcut || wantsLiveHomeEnd || wantsKeyboardReconnect }
    mutating func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    func validate(installation expected: String) throws {
        guard schema == 2, installation == expected, UUID(uuidString: installation) != nil, returnMode != .game else {
            throw KLFailure("Recovery journal has an unsupported schema or installation ID.")
        }
        guard keyboards.count <= 128, observed.count <= 128, Set(observed).count == observed.count,
              Set(keyboards.map(\.identity)).count == keyboards.count,
              notes.count <= 512, preferences.count <= 32,
              Set(preferences.map(\.key)).count == preferences.count else { throw KLFailure("Invalid recovery record count.") }
        let optionSources = Set(optionKeyUsages.map { String($0) })
        for owner in keyboards {
            let cleared = owner.cleared ?? []
            let supported = owner.after.allSatisfy { PresetKey.permits($0.key, $0.value) }
            guard observed.contains(owner.identity), !owner.sources.isEmpty,
                  Set(owner.before.keys).isSubset(of: owner.sources),
                  Set(cleared).count == cleared.count,
                  Set(cleared).isSubset(of: optionSources),
                  Set(cleared).isDisjoint(with: owner.after.keys),
                  cleared.allSatisfy({ owner.before[$0] != nil && owner.before[$0] != UInt64($0) }),
                  supported else { throw KLFailure("Invalid owned keyboard source.") }
        }
        for identity in observed {
            guard !identity.boot.isEmpty, UInt64(identity.id) != nil else { throw KLFailure("Invalid keyboard identity.") }
        }
        if let home = binding {
            guard !home.keys.isEmpty, Set(home.keys).count == home.keys.count,
                  home.keys.allSatisfy({ homeBindings[$0] != nil }), home.after.present,
                  home.before.present == (home.before.mode != nil), home.after.mode != nil else { throw KLFailure("Invalid Home/End recovery record.") }
            let after = try BindingFile.entries(home.after)
            _ = try BindingFile.entries(home.before)
            guard home.keys.allSatisfy({ after[$0] as? String == homeBindings[$0] }) else { throw KLFailure("Unexpected owned Home/End value.") }
        }
        for pref in preferences {
            guard pref.key.domain.keys.contains(pref.key.key), pref.after == pref.key.domain.wanted,
                  pref.before?.valid(for: pref.key.domain) ?? true else { throw KLFailure("Invalid owned preference.") }
        }
        if let mouse = mouse, ![0, 1].contains(mouse.before) || mouse.after != 1 || (mouse.restoreTarget != nil && ![0, 1].contains(mouse.restoreTarget!)) { throw KLFailure("Invalid mouse recovery record.") }
        if let magnet = magnet, !magnet.path.hasPrefix("/") || !magnet.path.hasSuffix(".app") { throw KLFailure("Invalid Magnet restore path.") }
        if let awdl = awdl, !awdl.before || awdl.after { throw KLFailure("Invalid AWDL recovery record.") }
        if let audio = audio, UUID(uuidString: audio.token) == nil { throw KLFailure("Invalid audio recovery token.") }
        if mode == .off && phase == .stable && (ownsSettings || !observed.isEmpty) { throw KLFailure("Original mode contains active recovery records.") }
    }
}

struct Feature: Identifiable {
    enum Level { case ok, attention, inactive }
    var id: String { name }
    let name: String
    let detail: String
    let level: Level
}

struct KeyboardReadback {
    let matching: Int
    let total: Int

    var allMatch: Bool { total > 0 && matching == total }
}

struct Snapshot {
    let journal: Journal
    var features: [Feature]
    var alerts: [String]
    var keyboardReadback: KeyboardReadback?
    var devices: [Keyboard] = []
}
