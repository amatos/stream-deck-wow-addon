/// The keys the addon binds for each slot off macOS (docs/strip-format.md §9 and §9.1), as
/// Linux evdev key codes (linux/input-event-codes.h). Pure data; the Linux helper sends these
/// through a uinput virtual keyboard.
public enum LinuxKeyMap {
    /// Keypad keys for buttons 1...12: KP1-KP9, KP0, KPSLASH, KPASTERISK.
    public static let keyCodes: [UInt16] = [79, 80, 81, 75, 76, 77, 71, 72, 73, 82, 98, 55]

    public static let leftCtrl: UInt16 = 29
    public static let leftShift: UInt16 = 42
    public static let leftAlt: UInt16 = 56
    public static let numLock: UInt16 = 69

    /// Modifier keys for bars 1...5, in press order. Bar 5 is ALT-CTRL- off macOS.
    static let barModifiers: [[UInt16]] = [[leftCtrl, leftShift], [leftCtrl], [leftShift], [], [leftAlt, leftCtrl]]

    /// Every key the virtual keyboard has to declare.
    public static let allKeys: [UInt16] = keyCodes + [leftCtrl, leftShift, leftAlt, numLock]

    public struct Event: Equatable, Sendable {
        public var code: UInt16
        public var down: Bool

        public init(_ code: UInt16, down: Bool) {
            self.code = code
            self.down = down
        }
    }

    /// The key events that press a 0-based strip slot's binding, or nil when out of range.
    /// With NumLock off, keypad keys arrive as End, Down and so on, so NumLock is tapped first.
    public static func events(slot: Int, numLockOn: Bool) -> [Event]? {
        guard let (bar, button) = Spec.barButton(slot: slot) else { return nil }
        let modifiers = barModifiers[bar - 1]
        let key = keyCodes[button - 1]
        let numLock = numLockOn ? [] : [Event(numLock, down: true), Event(numLock, down: false)]
        return numLock + modifiers.map { Event($0, down: true) } + [Event(key, down: true), Event(key, down: false)]
            + modifiers.reversed().map { Event($0, down: false) }
    }
}
