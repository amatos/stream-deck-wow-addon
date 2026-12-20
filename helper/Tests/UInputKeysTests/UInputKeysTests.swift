import Foundation
import StripKit
import Testing

@testable import UInputKeys

@Suite struct VirtualKeyboardTests {
    @Test func reportsAMissingDevice() {
        #expect(throws: VirtualKeyboard.Failure(errno: ENOENT)) {
            try VirtualKeyboard(path: "/nonexistent/uinput")
        }
    }

    @Test func refusesAFileThatIsNotUInput() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: VirtualKeyboard.Failure.self) { try VirtualKeyboard(path: file.path) }
    }

    @Test func describesTheFailure() {
        #expect(VirtualKeyboard.Failure(errno: EACCES).description == String(cString: strerror(EACCES)))
    }
}
