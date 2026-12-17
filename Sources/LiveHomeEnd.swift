import AppKit
import ApplicationServices
import Carbon

// Deciding whether an application is in scope is independent of its editor
// implementation. The only app identifiers here are exclusions chosen by the user.
enum LiveHomeEndScope {
    static func includes(_ identifier: String?, excluding exclusions: Set<String>) -> Bool {
        guard let identifier, !identifier.isEmpty else { return false }
        return !exclusions.contains(identifier.lowercased())
    }

    // A terminal, including a web terminal's hidden input, can expose a writable
    // AXTextArea. Inspect structural metadata on the control and its containers.
    static func protectedContext(_ metadata: [String]) -> Bool {
        metadata.contains { field in
            let tag = field.lowercased()
            return tag.contains("terminal") || tag.contains("xterm") || tag.contains("termview")
                || tag.contains("securetext") || tag.contains("secure text") || tag.contains("password")
                || tag.contains("passphrase") || tag.contains("터미널") || tag.contains("암호 필드")
        }
    }

    static func supportsFocus(role: String, editable: Bool?, valueSettable: Bool,
                              selectionSettable: () -> Bool) -> Bool {
        // Selecting text is possible in read-only documents and terminal buffers.
        guard editable != false, editable == true || valueSettable else { return false }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole: return true
        case kAXComboBoxRole, kAXGroupRole, "AXWebArea": return selectionSettable()
        default: return false
        }
    }

    // Check the input and its local containers. A web editor can have many
    // dozens of anonymous layout groups above it. Reaching a window or a
    // document root is not evidence of editability.
    static func safeContext<Node>(startingAt node: Node,
                                  inspect: (Node, Bool) -> (parent: Node?, boundary: Bool)?) -> Bool {
        var current = node
        for depth in 0...6 {
            guard let result = inspect(current, depth == 0) else { return false }
            if result.boundary { return true }
            guard let parent = result.parent else { return false }
            current = parent
        }
        return true
    }
}

private struct EditorContext {
    private static let names = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXParentAttribute, kAXIdentifierAttribute,
        kAXRoleDescriptionAttribute, "AXDOMIdentifier", "AXDOMClassList", "AXProtectedContent",
        "AXEnabled", "AXEditable", "AXReadOnly", "AXRequiredInputMode"
    ]

    private let values: [String: Any]
    let role: String
    let parent: AXUIElement?

    // Batch each level into one bounded request. Never request AXValue, text,
    // selection contents, window titles, or the underlying document.
    init?(_ element: AXUIElement, focused: Bool) {
        let names = focused ? Self.names + [kAXDescriptionAttribute] : Self.names
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
              let items = raw as? [Any], items.count == names.count else { return nil }
        var fields = [String: Any]()
        for (name, item) in zip(names, items) {
            if item is NSNull { continue }
            if CFGetTypeID(item as CFTypeRef) == AXValueGetTypeID() {
                var error = AXError.failure
                guard AXValueGetValue(item as! AXValue, .axError, &error),
                      error == .attributeUnsupported || error == .noValue else { return nil }
                continue
            }
            fields[name] = item
        }
        guard let role = fields[kAXRoleAttribute] as? String,
              fields[kAXSubroleAttribute] == nil || fields[kAXSubroleAttribute] is String else { return nil }
        self.role = role
        if let p = fields[kAXParentAttribute] {
            guard CFGetTypeID(p as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
            parent = (p as! AXUIElement)
        } else { parent = nil }
        values = fields
    }

    var protected: Bool {
        if let flag = values["AXProtectedContent"], flag as? Bool != false { return true }
        var tags = values.values.compactMap { $0 as? String }
        if let classes = values["AXDOMClassList"] as? [String] { tags += classes }
        return LiveHomeEndScope.protectedContext(tags)
    }

    func isEditor(_ element: AXUIElement) -> Bool {
        if let flag = values["AXEnabled"], flag as? Bool != true { return false }
        if let flag = values["AXReadOnly"], flag as? Bool != false { return false }
        if let flag = values["AXEditable"], !(flag is Bool) { return false }
        func writable(_ name: String) -> Bool {
            var canSet = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(element, name as CFString, &canSet) == .success && canSet.boolValue
        }
        return LiveHomeEndScope.supportsFocus(role: role, editable: values["AXEditable"] as? Bool,
                                             valueSettable: writable(kAXValueAttribute)) {
            writable(kAXSelectedTextRangeAttribute)
        }
    }

    static func allows(_ element: AXUIElement) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.045
        return LiveHomeEndScope.safeContext(startingAt: element) { current, focused in
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            _ = AXUIElementSetMessagingTimeout(current, 0.015)
            guard let info = EditorContext(current, focused: focused), !info.protected,
                  !focused || info.isEditor(current) else { return nil }
            return (info.parent, info.role == kAXWindowRole || info.role == kAXApplicationRole || info.role == "AXWebArea")
        }
    }
}

struct LiveHomeEndKey: Equatable {
    let code: CGKeyCode
    let flags: CGEventFlags
    let character: UInt16

    static func replacement(for code: CGKeyCode, flags: CGEventFlags) -> Self? {
        guard code == kVK_Home || code == kVK_End,
              !flags.contains(.maskAlternate), !flags.contains([.maskControl, .maskCommand]) else { return nil }
        let home = code == kVK_Home
        let document = !flags.intersection([.maskControl, .maskCommand]).isEmpty
        var outputFlags: CGEventFlags = [.maskCommand, .maskNumericPad]
        if flags.contains(.maskShift) { outputFlags.insert(.maskShift) }
        if document {
            return Self(code: CGKeyCode(home ? kVK_UpArrow : kVK_DownArrow), flags: outputFlags,
                        character: home ? 0xF700 : 0xF701)
        }
        return Self(code: CGKeyCode(home ? kVK_LeftArrow : kVK_RightArrow), flags: outputFlags,
                    character: home ? 0xF702 : 0xF703)
    }

    func apply(to event: CGEvent) {
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(code))
        event.flags = flags
        var unicode = character
        event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unicode)
    }
}

// Never start translating halfway through a held key. A focus or permission
// change cancels that sequence, even within the same app.
struct LiveKeySequence<Focus: Equatable> {
    private var held: [CGKeyCode: (Focus, LiveHomeEndKey)] = [:]

    mutating func cancel() { held.removeAll() }

    mutating func translate(code: CGKeyCode, flags: CGEventFlags, up: Bool, repeated: Bool,
                            secure: Bool, focus: () -> Focus?) -> LiveHomeEndKey? {
        if secure { cancel(); return nil }
        if up || repeated {
            guard let (previous, output) = held[code] else { return nil }
            guard previous == focus() else { held[code] = nil; return nil }
            if up { held[code] = nil }
            return output
        }
        held[code] = nil
        guard let replacement = LiveHomeEndKey.replacement(for: code, flags: flags),
              let editor = focus() else { return nil }
        held[code] = (editor, replacement)
        return replacement
    }
}

final class LiveHomeEnd {
    private let statusChanged: (LiveHomeEndStatus) -> Void
    private var observers = [NSObjectProtocol]()
    private var enabled = false
    private var exclusions = Set<String>()
    private var status: LiveHomeEndStatus = .off
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var targetPID: pid_t?
    private var target: AXUIElement?
    private var sequence = LiveKeySequence<AXUIElement>()

    init(statusChanged: @escaping (LiveHomeEndStatus) -> Void) {
        self.statusChanged = statusChanged
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        observers.append(center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in self?.detach() })
    }

    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        detach()
    }

    func configure(enabled: Bool, exclusions: Set<String>) {
        self.enabled = enabled
        self.exclusions = Set(exclusions.map { $0.lowercased() })
        refresh()
    }

    private func report(_ next: LiveHomeEndStatus) {
        guard status != next else { return }
        status = next
        statusChanged(next)
    }

    private func refresh() {
        guard enabled else { detach(); report(.off); return }
        guard AXIsProcessTrusted() else { detach(); report(.accessibility); return }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              LiveHomeEndScope.includes(app.bundleIdentifier, excluding: exclusions) else {
            detach(); report(.ready); return
        }
        let pid = app.processIdentifier
        if targetPID == pid, let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) { return }
        detach()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let eventTap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                                   eventsOfInterest: mask, callback: { _, type, event, context in
            if let context { Unmanaged<LiveHomeEnd>.fromOpaque(context).takeUnretainedValue().handle(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            report(CGPreflightListenEventAccess() ? .unavailable : .inputMonitoring)
            return
        }
        let application = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(application, 0.025)
        target = application; targetPID = pid; tap = eventTap; source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        report(.active)
        // Request the editor accessibility tree from engines which expose
        // this capability. Do this at activation, outside the input callback.
        var supported = DarwinBoolean(false)
        let manual = "AXManualAccessibility" as CFString
        if AXUIElementIsAttributeSettable(application, manual, &supported) == .success, supported.boolValue {
            _ = AXUIElementSetAttributeValue(application, manual, kCFBooleanTrue)
        }
    }

    private func detach() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil; tap = nil; target = nil; targetPID = nil
        sequence.cancel()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            sequence.cancel()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown, .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard code == kVK_Home || code == kVK_End, let target, let targetPID else { return }
            let output = sequence.translate(code: CGKeyCode(code), flags: event.flags, up: type == .keyUp,
                                            repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                            secure: IsSecureEventInputEnabled()) {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID,
                      let editor = Self.focusedElement(in: target), EditorContext.allows(editor),
                      Self.focusedElement(in: target) == editor, !IsSecureEventInputEnabled() else { return nil }
                return editor
            }
            output?.apply(to: event)
        default: break
        }
    }

    private static func focusedElement(in app: AXUIElement) -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
    }
}
