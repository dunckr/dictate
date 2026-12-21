import AppKit

/// Takes Cmd+K (and Esc while recording) from every app with a session event
/// tap, so it fires before Herdr and anything else. Needs Accessibility.
final class Hotkey {
    static let kKey: Int64 = 40
    static let escKey: Int64 = 53

    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    var onEscape: () -> Void = {}
    var isRecording: () -> Bool = { false }
    /// True when the focused app should keep Cmd+K.
    var passThrough: () -> Bool = { false }

    private var tap: CFMachPort?
    /// Set after we swallow a K down, so the matching up is swallowed too even
    /// if Cmd was released first.
    private var holdingK = false

    /// Returns false when Accessibility has not been granted yet.
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: hotkeyCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if code == Self.escKey, isRecording() {
            if type == .keyDown, !isRepeat { onEscape() }
            return nil
        }
        guard code == Self.kKey else { return Unmanaged.passUnretained(event) }

        if type == .keyDown {
            if holdingK { return nil } // auto-repeat
            let mods = event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
            guard mods == .maskCommand, isRecording() || !passThrough() else {
                return Unmanaged.passUnretained(event)
            }
            holdingK = true
            if !isRepeat { onDown() }
            return nil
        }
        if type == .keyUp, holdingK {
            holdingK = false
            onUp()
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

private let hotkeyCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<Hotkey>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
}
