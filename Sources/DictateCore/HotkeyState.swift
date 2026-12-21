import Foundation

/// Tap or hold on one key. Pure logic so it can be tested without an event tap.
///
/// * idle + down: start recording
/// * recording + up after holding past the threshold: stop (hold mode)
/// * recording + up after a short press: keep recording (tap mode)
/// * recording + second down: stop (tap mode)
public struct HotkeyState {
    public enum Action: Equatable { case none, start, stop }

    public var holdThreshold: TimeInterval
    public private(set) var recording = false
    private var pressedAt: TimeInterval?

    public init(holdThreshold: TimeInterval) { self.holdThreshold = holdThreshold }

    public mutating func keyDown(at time: TimeInterval) -> Action {
        if recording {
            recording = false
            pressedAt = nil
            return .stop
        }
        recording = true
        pressedAt = time
        return .start
    }

    public mutating func keyUp(at time: TimeInterval) -> Action {
        guard recording, let start = pressedAt else { return .none }
        pressedAt = nil
        if time - start >= holdThreshold {
            recording = false
            return .stop
        }
        return .none
    }

    /// Esc, or recording stopped some other way (menu, error).
    public mutating func reset() {
        recording = false
        pressedAt = nil
    }
}
