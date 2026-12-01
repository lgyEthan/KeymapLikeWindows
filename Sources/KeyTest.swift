import AppKit
import Carbon
import SwiftUI

struct KeyTestStroke {
    struct Modifier {
        let flag: NSEvent.ModifierFlags
        let symbol: String
        let name: String
    }

    static let modifiers: [Modifier] = [
        Modifier(flag: .control, symbol: "⌃", name: "Control"),
        Modifier(flag: .option, symbol: "⌥", name: "Option"),
        Modifier(flag: .shift, symbol: "⇧", name: "Shift"),
        Modifier(flag: .command, symbol: "⌘", name: "Command")
    ]
    private static let trackedFlags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    private static let navigationKeys: [Int: String] = [
        NSHomeFunctionKey: "Home", NSEndFunctionKey: "End",
        NSLeftArrowFunctionKey: "Left", NSRightArrowFunctionKey: "Right",
        NSUpArrowFunctionKey: "Up", NSDownArrowFunctionKey: "Down",
        NSPageUpFunctionKey: "Page Up", NSPageDownFunctionKey: "Page Down"
    ]
    private static let navigationCodes: [Int: String] = [
        kVK_Home: "Home", kVK_End: "End",
        kVK_LeftArrow: "Left", kVK_RightArrow: "Right",
        kVK_UpArrow: "Up", kVK_DownArrow: "Down",
        kVK_PageUp: "Page Up", kVK_PageDown: "Page Down"
    ]
    private static let specialCodes: [Int: String] = [
        kVK_Escape: "Escape", kVK_Tab: "Tab", kVK_Return: "Return",
        kVK_ANSI_KeypadEnter: "Enter", kVK_Delete: "Delete", kVK_ForwardDelete: "Forward Delete",
        kVK_Space: "Space", kVK_CapsLock: "Caps Lock"
    ]

    let flags: NSEvent.ModifierFlags
    let key: String?
    let movesInSample: Bool

    init(_ event: NSEvent) {
        flags = event.modifierFlags.intersection(Self.trackedFlags)
        let code = Int(event.keyCode)
        guard event.type == .keyDown else {
            key = event.type == .flagsChanged && code == kVK_CapsLock ? "Caps Lock" : nil
            movesInSample = false
            return
        }

        let characters = event.charactersIgnoringModifiers ?? ""
        let scalar = characters.unicodeScalars.first.map { Int($0.value) }
        if let navigation = scalar.flatMap({ Self.navigationKeys[$0] }) ?? Self.navigationCodes[code] {
            key = navigation
            movesInSample = true
            return
        }

        movesInSample = false
        if let name = Self.specialCodes[code] {
            key = name
        } else if let scalar, (NSF1FunctionKey...NSF35FunctionKey).contains(scalar) {
            key = "F\(scalar - NSF1FunctionKey + 1)"
        } else if let character = characters.first,
                  !character.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            key = String(character).uppercased()
        } else {
            key = "Key \(code)"
        }
    }

    var description: String {
        var parts = Self.modifiers.filter { flags.contains($0.flag) }.map(\.symbol)
        if let key { parts.append(key) }
        return parts.joined(separator: " + ")
    }
}

enum KeyTestSample {
    static let text = "The quick brown fox jumps over the dog.\nTry Home or End on either line."
    static let startingRange = NSRange(location: 12, length: 0)

    static func position(_ range: NSRange, in text: String) -> String {
        let string = text as NSString
        let start = max(0, min(range.location, string.length))
        let end = start + max(0, min(range.length, string.length - start))
        func location(_ offset: Int) -> (line: Int, column: Int) {
            let lines = string.substring(to: offset).components(separatedBy: "\n")
            return (lines.count, (lines.last?.count ?? 0) + 1)
        }
        let first = location(start)
        guard start != end else { return "Line \(first.line) · Column \(first.column)" }
        let last = location(end)
        return "Selection · \(first.line):\(first.column)–\(last.line):\(last.column)"
    }
}

final class KeyTestState: ObservableObject {
    @Published var held: NSEvent.ModifierFlags = []
    @Published var lastInput: String?
    @Published var position = KeyTestSample.position(KeyTestSample.startingRange, in: KeyTestSample.text)
    @Published var keyboards: [Keyboard]?
    private var watcher: NSObject?

    func startReadingKeymaps() {
        watcher = KLWatchHIDDevices { [weak self] in self?.readKeymaps() }
        readKeymaps()
    }

    func stopReadingKeymaps() { watcher = nil }

    func readKeymaps() {
        keyboards = try? SystemBackend(paths: .user()).keyboards()
    }

    func receive(_ stroke: KeyTestStroke, type: NSEvent.EventType) {
        let newlyPressed = stroke.flags.subtracting(held)
        if held != stroke.flags { held = stroke.flags }
        if type == .keyDown || (type == .flagsChanged && (!newlyPressed.isEmpty || stroke.key != nil)) {
            lastInput = stroke.description
        }
    }
}

private final class KeySampleTextView: NSTextView {
    var lostFocus: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.initialFirstResponder = self
        window.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { lostFocus?() }
        return resigned
    }
}

private struct KeySampleView: NSViewRepresentable {
    let model: KeyTestState
    let resetCount: Int

    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: KeyTestState
        var resetCount: Int
        weak var sample: KeySampleTextView?
        private var monitor: Any?
        private var windowObserver: NSObjectProtocol?

        init(model: KeyTestState, resetCount: Int) {
            self.model = model
            self.resetCount = resetCount
        }

        func watch(_ view: KeySampleTextView) {
            sample = view
            view.lostFocus = { [weak self] in self?.model.held = [] }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
                guard let self, let sample = self.sample, let window = sample.window,
                      window.isKeyWindow, window.firstResponder === sample,
                      event.window == nil || event.window === window else { return event }

                let stroke = KeyTestStroke(event)
                self.model.receive(stroke, type: event.type)
                guard event.type == .keyDown else { return event }
                if event.keyCode == UInt16(kVK_Tab) && !stroke.flags.contains(.command) {
                    if stroke.flags.contains(.shift) { window.selectPreviousKeyView(sample) }
                    else { window.selectNextKeyView(sample) }
                    return nil
                }

                // Let AppKit handle actual navigation. Keep other input in
                // the tester so a copy or paste test has no clipboard effects.
                if stroke.movesInSample || (stroke.flags == .command && (stroke.key == "W" || stroke.key == "Q")) {
                    return event
                }
                return nil
            }
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                      object: nil, queue: .main) { [weak self] note in
                if let window = note.object as? NSWindow, window === self?.sample?.window {
                    self?.model.held = []
                }
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
            monitor = nil
            windowObserver = nil
        }

        deinit { stopWatching() }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let sample else { return }
            model.position = KeyTestSample.position(sample.selectedRange(), in: sample.string)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model, resetCount: resetCount) }

    func makeNSView(context: Context) -> KeySampleTextView {
        let sample = KeySampleTextView()
        sample.isRichText = false
        sample.isVerticallyResizable = false
        sample.isHorizontallyResizable = false
        sample.textContainer?.widthTracksTextView = true
        sample.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        sample.textContainerInset = NSSize(width: 10, height: 10)
        sample.string = KeyTestSample.text
        sample.setSelectedRange(KeyTestSample.startingRange)
        sample.setAccessibilityLabel("Home and End sample text")
        sample.delegate = context.coordinator
        context.coordinator.watch(sample)
        return sample
    }

    func updateNSView(_ sample: KeySampleTextView, context: Context) {
        guard context.coordinator.resetCount != resetCount else { return }
        context.coordinator.resetCount = resetCount
        DispatchQueue.main.async { [weak sample] in
            guard let sample else { return }
            if sample.string != KeyTestSample.text { sample.string = KeyTestSample.text }
            sample.setSelectedRange(KeyTestSample.startingRange)
            sample.window?.makeFirstResponder(sample)
        }
    }

    static func dismantleNSView(_ view: KeySampleTextView, coordinator: Coordinator) {
        coordinator.stopWatching()
    }
}

struct KeyTestView: View {
    @ObservedObject var model: KeyTestState
    @State private var resetCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Press keys in the sample to see the input delivered by macOS.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 7) {
                ForEach(KeyTestStroke.modifiers, id: \.name) { modifier in
                    let held = model.held.contains(modifier.flag)
                    VStack(spacing: 3) {
                        Text(modifier.symbol).font(.title2)
                        Text(modifier.name).font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(held ? Color.white : Color.primary)
                    .background(held ? Color(red: 0.13, green: 0.34, blue: 0.77) : Color.primary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(modifier.name)
                    .accessibilityValue(held ? "Pressed" : "Released")
                }
            }
            HStack(spacing: 9) {
                Text("Last input").foregroundStyle(.secondary)
                Text(model.lastInput ?? "—").fontWeight(.semibold).monospaced()
            }
            .font(.callout)
            .accessibilityElement(children: .combine)

            Divider()
            Text("Home / End").font(.headline)
            KeySampleView(model: model, resetCount: resetCount)
                .frame(height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false))
            HStack {
                Text(model.position).font(.callout).monospacedDigit()
                Spacer()
                Button("Reset Sample") { resetCount += 1 }
            }

            Divider()
            HStack {
                Text("Effective keyboard assignments").font(.headline)
                Spacer()
                Button("Refresh") { model.readKeymaps() }
            }
            if let keyboards = model.keyboards, !keyboards.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(keyboards, id: \.id) { keyboard in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(keyboard.name).fontWeight(.medium)
                                ForEach(PresetKey.allCases, id: \.self) { key in
                                    HStack {
                                        Text(key.rawValue)
                                        Spacer()
                                        Text(output(for: key, on: keyboard)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityElement(children: .contain)
                        }
                    }
                    .font(.callout)
                }
                .frame(maxHeight: 165)
            } else {
                Text(model.keyboards == nil ? "Keyboard assignments unavailable" : "No keyboards connected")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 448)
    }

    private func output(for key: PresetKey, on keyboard: Keyboard) -> String {
        let names = key.usages.map { usage -> String in
            let destination = keyboard.map[String(usage)] ?? usage
            return PresetKey.allCases.first { $0.usages.contains(destination) }?.rawValue
                ?? String(format: "0x%llX", destination)
        }
        if names.count == 2 && names[0] != names[1] {
            return "Left \(names[0]) · Right \(names[1])"
        }
        return names[0]
    }
}
