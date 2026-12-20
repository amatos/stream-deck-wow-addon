import DeckLink
import StripKit
import Testing

@Suite struct KeyFaceTests {
    func face(_ slot: SlotState?) -> KeyFace {
        KeyFace(connected: true, slot: slot, iconLoaded: true)
    }

    @Test func dropsCountsWhenThereIsNoCount() {
        var slot = SlotState(iconID: 1, hasAction: true, usable: true)
        slot.count = 5
        #expect(face(slot).count == nil)
        slot.hasCount = true
        #expect(face(slot).count == 5)
    }

    @Test func dimmedMeansUnusableForReasonsOtherThanMana() {
        #expect(face(SlotState(iconID: 1, hasAction: true)).dimmed)
        #expect(!face(SlotState(iconID: 1, hasAction: true, noMana: true)).dimmed)
        #expect(!face(SlotState(iconID: 1, hasAction: true, usable: true)).dimmed)
        #expect(!face(nil).dimmed)
    }

    @Test func equalStatesGiveEqualFaces() {
        let a = SlotState(iconID: 9, hasAction: true, usable: true, rangeApplies: true, inRange: true)
        var b = a
        b.inRange = false  // range is not shown, so it does not change the face
        #expect(face(a) == face(b))
        b.glow = true
        #expect(face(a) != face(b))
    }
}
