import DeckLink
import StripKit
import Testing

@testable import WoWBarsLinux

@Suite struct KeyPressTests {
    @Test func sendsOnlyToTheFocusedWindow() {
        let events = LinuxKeyMap.events(slot: 0, numLockOn: true)!
        #expect(KeyPress.plan(slot: 0, hasWindow: true, focused: true, numLockOn: true) == .send(events))
        #expect(KeyPress.plan(slot: 0, hasWindow: true, focused: false, numLockOn: true) == .notFocused)
        #expect(KeyPress.plan(slot: 0, hasWindow: false, focused: false, numLockOn: nil) == .noWindow)
    }

    @Test func tapsNumLockOnlyWhenItIsKnownToBeOff() {
        let tap = [LinuxKeyMap.Event(LinuxKeyMap.numLock, down: true), LinuxKeyMap.Event(LinuxKeyMap.numLock, down: false)]
        guard case .send(let off) = KeyPress.plan(slot: 0, hasWindow: true, focused: true, numLockOn: false) else {
            Issue.record("not sent")
            return
        }
        #expect(Array(off.prefix(2)) == tap)
        #expect(KeyPress.plan(slot: 0, hasWindow: true, focused: true, numLockOn: nil) == .send(LinuxKeyMap.events(slot: 0, numLockOn: true)!))
    }

    @Test func refusesUnknownSlots() {
        #expect(KeyPress.plan(slot: Spec.slots, hasWindow: true, focused: true, numLockOn: true) == .badSlot)
        #expect(KeyPress.plan(slot: -1, hasWindow: true, focused: true, numLockOn: true).refusal != nil)
        #expect(KeyPress.send([]).refusal == nil)
    }
}

@Suite struct KeyFeedTests {
    func frame(_ slots: [Int: SlotState]) -> StripFrame {
        StripFrame(
            sequence: 1, flags: GlobalFlags(),
            slots: (0..<Spec.slots).map { slots[$0] ?? SlotState() })
    }

    @Test func reportsEveryKeyFirstThenOnlyChanges() {
        var feed = KeyFeed()
        let spell = SlotState(iconID: 7, hasAction: true, usable: true)
        #expect(feed.changes(connected: true, frame: frame([3: spell]), iconLoaded: { _ in false }).count == Spec.slots)
        #expect(feed.changes(connected: true, frame: frame([3: spell]), iconLoaded: { _ in false }).isEmpty)

        let loaded = feed.changes(connected: true, frame: frame([3: spell]), iconLoaded: { $0 == 7 })
        #expect(loaded.map(\.slot) == [3])
        #expect(loaded.first?.face.iconLoaded == true)

        var glowing = spell
        glowing.glow = true
        #expect(feed.changes(connected: true, frame: frame([3: glowing]), iconLoaded: { $0 == 7 }).map(\.slot) == [3])
    }

    @Test func fadesEveryKeyWhenTheStripIsLost() {
        var feed = KeyFeed()
        _ = feed.changes(connected: true, frame: frame([:]), iconLoaded: { _ in false })
        let lost = feed.changes(connected: false, frame: frame([:]), iconLoaded: { _ in false })
        #expect(lost.count == Spec.slots)
        #expect(lost.allSatisfy { !$0.face.connected })
    }
}
