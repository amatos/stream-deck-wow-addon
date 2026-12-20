import StripKit

/// What to do with a key press from the plugin.
enum KeyPress: Equatable {
    /// Send these events through the virtual keyboard.
    case send([LinuxKeyMap.Event])
    case badSlot
    case noWindow
    case notFocused

    /// Decides what to send for a slot. Keys from the virtual keyboard go to whatever has focus,
    /// so nothing is sent unless WoW's window has it. An unknown Num Lock state counts as on:
    /// tapping Num Lock when it's already on would turn the keypad into arrow keys.
    static func plan(slot: Int, hasWindow: Bool, focused: Bool, numLockOn: Bool?) -> KeyPress {
        guard let events = LinuxKeyMap.events(slot: slot, numLockOn: numLockOn ?? true) else { return .badSlot }
        guard hasWindow else { return .noWindow }
        guard focused else { return .notFocused }
        return .send(events)
    }

    /// Why a press wasn't sent, for the log.
    var refusal: String? {
        switch self {
        case .send: nil
        case .badSlot: "no key for that slot"
        case .noWindow: "WoW's window isn't open"
        case .notFocused: "WoW's window doesn't have the keyboard focus"
        }
    }
}
