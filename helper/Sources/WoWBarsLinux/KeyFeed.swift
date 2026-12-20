import DeckLink
import StripKit

/// Remembers the face each Stream Deck key shows, and reports the keys whose face changed, so
/// only those are rendered and sent again.
struct KeyFeed {
    private var faces: [Int: KeyFace] = [:]

    /// The slots whose face differs from the last call, with their new face.
    mutating func changes(connected: Bool, frame: StripFrame?, iconLoaded: (Int) -> Bool) -> [(slot: Int, face: KeyFace)] {
        var changed: [(slot: Int, face: KeyFace)] = []
        for slot in 0..<Spec.slots {
            let state = frame?.slots[slot]
            let face = KeyFace(connected: connected, slot: state, iconLoaded: state.map { iconLoaded($0.iconID) } ?? false)
            guard faces[slot] != face else { continue }
            faces[slot] = face
            changed.append((slot, face))
        }
        return changed
    }
}
