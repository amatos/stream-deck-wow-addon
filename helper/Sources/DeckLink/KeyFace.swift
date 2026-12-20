import StripKit

/// Everything that changes how one Stream Deck key looks. Equal faces render identically,
/// so the helper only re-renders and re-sends a key when its face changes.
public struct KeyFace: Hashable, Sendable {
    public var connected: Bool
    public var hasAction: Bool
    public var iconID: Int
    public var iconLoaded: Bool
    public var usable: Bool
    public var noMana: Bool
    public var glow: Bool
    public var count: Int?
    public var hasCount: Bool

    public init(connected: Bool, slot: SlotState?, iconLoaded: Bool) {
        self.connected = connected
        hasAction = slot?.hasAction ?? false
        iconID = slot?.iconID ?? 0
        self.iconLoaded = iconLoaded
        usable = slot?.usable ?? false
        noMana = slot?.noMana ?? false
        glow = slot?.glow ?? false
        hasCount = slot?.hasCount ?? false
        count = hasCount ? slot?.count : nil
    }

    /// Unusable for any reason other than lack of mana (which gets its own tint).
    public var dimmed: Bool { hasAction && !usable && !noMana }
}
