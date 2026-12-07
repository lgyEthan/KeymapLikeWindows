import AppKit
import ApplicationServices
import Carbon

enum LiveHomeEndScope {
    static func supportsApplication(_ bundleIdentifier: String?) -> Bool {
        // Terminal views can advertise AXTextArea even while a child process
        // reads raw input or a password. Only attach to supported GUI editors.
        switch bundleIdentifier {
        case "com.apple.finder", "com.apple.TextEdit", "com.tinyspeck.slackmacgap", "notion.id",
             "com.giyeoklee.keymaplikewindows.test-keys": return true
        default: return false
        }
    }

    static func supportsFocus(role: String, subrole: String?, selectionIsSettable: () -> Bool) -> Bool {
        guard role != kAXSecureTextFieldSubrole, subrole != kAXSecureTextFieldSubrole else { return false }
        if role == kAXTextAreaRole || role == kAXTextFieldRole { return true }
        return (role == kAXGroupRole || role == "AXWebArea") && selectionIsSettable()
    }
}

struct SlackHomeEndKey: Equatable {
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

// Keep the tap on the active app, and translate Home/End only when an
// editable text control has focus.
final class SlackHomeEnd {
    private let statusChanged: (SlackHomeEndStatus) -> Void
    private var observer: NSObjectProtocol?
    private var enabled = false
    private var status: SlackHomeEndStatus = .off
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var targetPID: pid_t?
    private var target: AXUIElement?
    private var held: [CGKeyCode: SlackHomeEndKey] = [:]

    init(statusChanged: @escaping (SlackHomeEndStatus) -> Void) {
        self.statusChanged = statusChanged
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        detach()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        refresh()
    }

    private func report(_ next: SlackHomeEndStatus) {
        guard status != next else { return }
        status = next
        statusChanged(next)
    }

    private func refresh() {
        guard enabled else { detach(); report(.off); return }
        guard AXIsProcessTrusted() else { detach(); report(.accessibility); return }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              LiveHomeEndScope.supportsApplication(app.bundleIdentifier) else {
            detach(); report(.ready); return
        }
        let pid = app.processIdentifier
        if targetPID == pid { return }
        detach()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let eventTap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                                   eventsOfInterest: mask, callback: { _, type, event, context in
            if let context { Unmanaged<SlackHomeEnd>.fromOpaque(context).takeUnretainedValue().handle(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            report(CGPreflightListenEventAccess() ? .unavailable : .inputMonitoring)
            return
        }
        let application = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(application, 0.05)
        target = application; targetPID = pid; tap = eventTap; source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        report(.active)
    }

    private func detach() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil; tap = nil; target = nil; targetPID = nil
        held.removeAll()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            held.removeAll()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown, .keyUp:
            guard !IsSecureEventInputEnabled() else { held.removeAll(); return }
            let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            if type == .keyUp {
                held.removeValue(forKey: code)?.apply(to: event)
            } else if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                held[code]?.apply(to: event)
            } else if let replacement = SlackHomeEndKey.replacement(for: code, flags: event.flags), textFieldIsFocused() {
                held[code] = replacement
                replacement.apply(to: event)
            }
        default: break
        }
    }

    private func textFieldIsFocused() -> Bool {
        guard let target else { return false }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        _ = AXUIElementSetMessagingTimeout(element, 0.05)
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String else { return false }
        var value: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value)
        guard subroleResult == .success || subroleResult == .attributeUnsupported || subroleResult == .noValue else { return false }
        let subrole = value as? String
        if subroleResult == .success && subrole == nil { return false }
        return LiveHomeEndScope.supportsFocus(role: role, subrole: subrole) {
            // Rich Chromium editors can use an editable group with a settable selection.
            var settable = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success
                && settable.boolValue
        }
    }
}
