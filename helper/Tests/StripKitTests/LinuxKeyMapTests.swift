import Foundation
import Testing

@testable import StripKit

@Suite struct LinuxKeyMapTests {
    func codes(_ slot: Int, numLockOn: Bool = true) -> [String] {
        (LinuxKeyMap.events(slot: slot, numLockOn: numLockOn) ?? []).map { "\($0.down ? "+" : "-")\($0.code)" }
    }

    @Test func pressesModifiersAroundTheKeypadKey() {
        // Bar 1 button 1: CTRL-SHIFT-NUMPAD1.
        #expect(codes(0) == ["+29", "+42", "+79", "-79", "-42", "-29"])
        // Bar 2 button 12: CTRL-NUMPADMULTIPLY.
        #expect(codes(23) == ["+29", "+55", "-55", "-29"])
        // Bar 3 button 11: SHIFT-NUMPADDIVIDE.
        #expect(codes(34) == ["+42", "+98", "-98", "-42"])
        // Bar 4 button 10: NUMPAD0.
        #expect(codes(45) == ["+82", "-82"])
        // Bar 5 button 5: ALT-CTRL-NUMPAD5.
        #expect(codes(52) == ["+56", "+29", "+76", "-76", "-29", "-56"])
    }

    @Test func turnsNumLockOnFirstWhenItIsOff() {
        #expect(codes(45, numLockOn: false) == ["+69", "-69", "+82", "-82"])
    }

    @Test func coversEveryButtonInKeypadOrder() {
        let keys = (0..<12).map { codes(36 + $0)[0] }
        #expect(keys == ["+79", "+80", "+81", "+75", "+76", "+77", "+71", "+72", "+73", "+82", "+98", "+55"])
    }

    @Test func rejectsOutOfRangeSlots() {
        #expect(LinuxKeyMap.events(slot: -1, numLockOn: true) == nil)
        #expect(LinuxKeyMap.events(slot: 60, numLockOn: true) == nil)
    }

    @Test func declaresEveryKeyItSends() {
        for slot in 0..<60 {
            for event in LinuxKeyMap.events(slot: slot, numLockOn: false) ?? [] {
                #expect(LinuxKeyMap.allKeys.contains(event.code))
            }
        }
    }

    /// Bar 5 off macOS must match the addon's binding.
    @Test func agreesWithTheAddonBindings() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../addon/StreamDeckBars/Bindings.lua")
        let lua = try String(contentsOf: url, encoding: .utf8)
        #expect(lua.contains(#"Bindings.PREFIXES = { "CTRL-SHIFT-", "CTRL-", "SHIFT-", "" }"#))
        #expect(lua.contains(#"Bindings.BAR5_OTHER = "ALT-CTRL-""#))
    }
}
