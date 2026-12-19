import Foundation
import Testing

@testable import StripKit

@Suite struct KeyMapTests {
    @Test func matchesTheSpecTable() throws {
        let first = try #require(KeyMap.key(slot: 0))
        #expect(first.keyCode == 0x53)
        #expect(first.modifiers == [.control, .shift])
        #expect(first.bindingName == "CTRL-SHIFT-NUMPAD1")

        let bar2Last = try #require(KeyMap.key(slot: 23))
        #expect(bar2Last.keyCode == 0x43)
        #expect(bar2Last.modifiers == [.control])
        #expect(bar2Last.bindingName == "CTRL-NUMPADMULTIPLY")

        let bar3Tenth = try #require(KeyMap.key(slot: 33))
        #expect(bar3Tenth.keyCode == 0x52)
        #expect(bar3Tenth.modifiers == [.shift])
        #expect(bar3Tenth.bindingName == "SHIFT-NUMPAD0")

        let bar4Last = try #require(KeyMap.key(slot: 47))
        #expect(bar4Last.keyCode == 0x43)
        #expect(bar4Last.modifiers == [])
        #expect(bar4Last.bindingName == "NUMPADMULTIPLY")

        let bar5First = try #require(KeyMap.key(slot: 48))
        #expect(bar5First.keyCode == 0x53)
        #expect(bar5First.modifiers == [.command])
        #expect(bar5First.bindingName == "META-NUMPAD1")
    }

    @Test func coversAllSlotsWithUniqueBindings() {
        let names = (0..<60).compactMap { KeyMap.key(slot: $0)?.bindingName }
        #expect(names.count == 60)
        #expect(Set(names).count == 60)
    }

    @Test func neverUsesOption() {
        for slot in 0..<60 {
            #expect(KeyMap.key(slot: slot)?.modifiers.contains(.option) == false)
        }
    }

    @Test func rejectsOutOfRangeSlots() {
        #expect(KeyMap.key(slot: -1) == nil)
        #expect(KeyMap.key(slot: 60) == nil)
    }

    @Test func listsModifierKeysInPressOrder() {
        #expect(KeyMap.modifierKeys([.shift, .control]) == [0x3B, 0x38])
        #expect(KeyMap.modifierKeys([]) == [])
        #expect(KeyMap.modifierKeys([.command, .option]) == [0x3A, 0x37])
    }

    /// The addon's Bindings.lua must bind exactly these names.
    @Test func agreesWithTheAddonBindings() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../addon/StreamDeckBars/Bindings.lua")
        let lua = try String(contentsOf: url, encoding: .utf8)
        // Bars 1-4, then bar 5 as the macOS client binds it (this helper is macOS only).
        #expect(lua.contains(#"Bindings.PREFIXES = { "CTRL-SHIFT-", "CTRL-", "SHIFT-", "" }"#))
        #expect(lua.contains(#"Bindings.BAR5_MAC = "META-""#))
        for name in KeyMap.keyNames { #expect(lua.contains("\"\(name)\"")) }
    }
}
