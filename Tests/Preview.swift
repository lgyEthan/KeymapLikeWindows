import SwiftUI
import AppKit

// Actual SwiftUI view rendered with display-only mock data. No normal app
// initialization, preference write, service registration or hotkey occurs.
@main struct PreviewImage {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 || args.count == 4, let appIcon = NSImage(contentsOfFile: args[1]) else { exit(2) }
        let scenario = args.count == 4 ? args[3] : "main"
        let model = AppModel(previewOnly: true)
        var journal = Journal(installation: UUID().uuidString)
        journal.mode = .windows
        if scenario == "slots-assigned-dark" {
            journal.mode = .presetA
            journal.options.presetA = KeyboardPreset(modifierPermutation: .reverseCycle)
        }
        journal.options.automatic = true
        journal.options.shortcut = true
        journal.activeOptions = journal.options
        if scenario == "recovery" {
            journal.phase = .recoveryRequired
            model.notice = AppNotice(kind: .warning, text: "Choose Original to retry restoration. A Home/End binding could not be verified.")
        }
        if scenario == "applying" {
            journal.mode = .off
            journal.activeOptions = Options(homeEnd: false)
            model.working = true
            model.applyingMode = .windows
        }
        if scenario.hasPrefix("mac-defaults") && scenario != "mac-defaults-prepare" {
            journal.mode = .off
            journal.activeOptions = Options(homeEnd: false)
            let blocked = scenario == "mac-defaults-blocked"
            let modifier = try SavedModifierMapping(scope: .current, key: SavedModifierMapping.prefix + "1452-1-0",
                                                    value: [["HIDKeyboardModifierMappingSrc": 0x7000000E0,
                                                             "HIDKeyboardModifierMappingDst": 0x7000000E3]], forced: false)
            let bindings = try BindingFile.encoded(["\u{F729}": "moveToLeftEndOfLine:"], mode: 0o600)
            model.keyboardResetReview = KeyboardResetReview(
                boot: "preview-boot",
                keyboards: [Keyboard(id: "1", name: "External Keyboard", map: [String(0x7000000E0): 0x7000000E3])],
                modifiers: [modifier], bindings: bindings,
                blockers: blocked ? ["Karabiner’s virtual keyboard is active. Quit Karabiner-Elements and scan again."] : [],
                keyboardHandlers: []
            )
        }
        let matching = scenario == "keymap-mismatch" ? 1 : 2
        model.snapshot = Snapshot(journal: journal, features: [
            Feature(name: "Modifier keys", detail: "\(matching) of 2 keyboard services match", level: matching == 2 ? .ok : .attention),
            Feature(name: "Home / End", detail: "Bindings saved · reopen editors", level: .ok)
        ], alerts: ["Reopen Finder and other affected apps to reload Home/End."],
           keyboardReadback: journal.mode.isPreset ? KeyboardReadback(matching: matching, total: 2) : nil)
        model.agentMessage = "Ctrl + Option + G active · auto reapply"
        let content: AnyView
        switch scenario {
        case "preferences", "details":
            let tab: SettingsView.Tab = scenario == "details" ? .details : .preferences
            content = AnyView(SettingsView(model: model, options: journal.options, initialTab: tab))
        case "layout-a-dark", "layout-b-dark", "layout-b-assigned-dark":
            var options = journal.options
            if scenario == "layout-b-assigned-dark" { options.presetA = KeyboardPreset(modifierPermutation: .reverseCycle) }
            let slot: Mode = scenario == "layout-a-dark" ? .windows : .presetA
            content = AnyView(PresetLayoutEditor(model: model, slot: slot, options: options))
        case "mac-defaults", "mac-defaults-blocked", "mac-defaults-prepare":
            content = AnyView(SettingsView(model: model, options: journal.options, initialTab: .macDefaults))
        case "test-keys":
            let keys = KeyTestState()
            keys.held = .command
            keys.lastInput = "⌘ + C"
            content = AnyView(KeyTestView(model: keys))
        default:
            content = AnyView(MainView(model: model, appIcon: appIcon))
        }
        let dark = scenario.hasSuffix("dark")
        let view = content.environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, 2)
            .background(Color(nsColor: .windowBackgroundColor))
        // Cache the hosting view so the real AppKit switches are included.
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.wantsLayer = true
        host.layer?.contentsScale = 2
        let size = host.fittingSize
        guard size.width > 0, size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width * 2)),
                                            pixelsHigh: Int(ceil(size.height * 2)), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else {
            throw KLFailure("The UI could not be rendered in this session.")
        }
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw KLFailure("Preview PNG could not be encoded.")
        }
        try png.write(to: URL(fileURLWithPath: args[2]), options: .atomic)
    }
}
