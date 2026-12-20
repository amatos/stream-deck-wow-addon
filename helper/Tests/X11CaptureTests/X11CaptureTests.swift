import CXCB
import Foundation
import PNG
import StripKit
import Testing

@testable import X11Capture

@Suite struct X11CaptureHelperTests {
    @Test func readsBothWMClassNames() {
        #expect(X11Capture.classNames(Array("wow.exe\0Wow.exe\0".utf8)) == ["wow.exe", "wow.exe"])
        #expect(X11Capture.classNames([]) == [])
    }

    @Test func picksTheLargestWindow() {
        let ime = X11Capture.Window(id: 2, width: 1, height: 1)
        let game = X11Capture.Window(id: 1, width: 3840, height: 2160)
        #expect(X11Capture.largest([ime, game, ime]) == game)
        #expect(X11Capture.largest([]) == nil)
    }

    @Test func acceptsOnlyLittleEndianThirtyTwoBitPixels() {
        let lsb = Int(XCB_IMAGE_ORDER_LSB_FIRST.rawValue)
        let msb = Int(XCB_IMAGE_ORDER_MSB_FIRST.rawValue)
        #expect(X11Capture.isBGRX(depth: 24, bitsPerPixel: 32, byteOrder: lsb))
        #expect(X11Capture.isBGRX(depth: 32, bitsPerPixel: 32, byteOrder: lsb))
        #expect(!X11Capture.isBGRX(depth: 24, bitsPerPixel: 24, byteOrder: lsb))
        #expect(!X11Capture.isBGRX(depth: 16, bitsPerPixel: 16, byteOrder: lsb))
        #expect(!X11Capture.isBGRX(depth: 24, bitsPerPixel: 32, byteOrder: msb))
    }

    @Test func relatesAWindowToItsAncestorsBelowTheRoot() {
        // root 1000 > frame 10 > client 11 > child 12; 20 is another top-level window.
        let parents: [UInt32: UInt32] = [10: 1000, 11: 10, 12: 11, 20: 1000]
        func related(_ a: UInt32, _ b: UInt32) -> Bool {
            X11Capture.related(a, b, root: 1000, parent: { parents[$0] })
        }
        #expect(related(11, 11))
        #expect(related(12, 11))
        #expect(related(10, 11))
        #expect(!related(20, 11))
        #expect(!related(11, 20))
    }

    @Test func findsTheModifierBitOfAKey() {
        // Two keycodes per modifier: Shift, Lock, Control, Mod1, Mod2 (Num_Lock is 77), ...
        let map: [UInt8] = [50, 62, 66, 0, 37, 105, 64, 108, 77, 0, 0, 0, 0, 0, 0, 0]
        #expect(X11Capture.modifierMask(keycodes: map, perModifier: 2, matching: [77]) == 1 << 4)
        #expect(X11Capture.modifierMask(keycodes: map, perModifier: 2, matching: [99]) == nil)
        #expect(X11Capture.modifierMask(keycodes: [], perModifier: 0, matching: [77]) == nil)
    }

    @Test func reportsAMissingDisplay() {
        #expect(throws: X11Capture.Failure.noDisplay) { try X11Capture(display: ":31999") }
    }
}

/// Needs an X server: CI runs the tests under Xvfb. Draws the strip captured from WoW on Linux
/// into a window of its own, then finds, captures and decodes it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DISPLAY"] != nil, "needs an X display"))
struct X11CaptureDisplayTests {
    /// Each test gets its own class: tests run in parallel, and findWindow picks the largest match.
    let wmClass = "wowbars-test-\(UUID().uuidString.prefix(8)).exe"

    @Test func capturesAndDecodesAStripInAWindow() throws {
        let strip = try fixture()
        let window = try TestWindow(width: 200, height: 120, wmClass: wmClass)
        try window.draw(strip, x: 30, y: 40)

        let capture = try X11Capture()
        let found = try #require(capture.findWindow(wmClass: wmClass))
        #expect(found.id == window.id)
        #expect((found.width, found.height) == (200, 120))
        #expect(capture.findWindow(wmClass: "no-such-class.exe") == nil)

        let (g, frame) = try capture.grab(found) { try StripDecoder.search($0).get() }
        #expect(g == StripGeometry(originX: 32, originY: 42, pitch: 1))
        #expect(frame.version == 5)
        #expect(frame.sequence == 85)
        #expect(frame.slots.filter(\.hasAction).count == 23)

        // A second grab reuses the shared memory segment.
        let again = try capture.grab(found) { $0.rgb(0, 0) }
        #expect(again == (0, 0, 0))
    }

    @Test func reportsFocusAndNumLock() throws {
        let window = try TestWindow(width: 50, height: 50, wmClass: wmClass)
        let capture = try X11Capture()
        let found = try #require(capture.findWindow(wmClass: wmClass))
        // A window manager (KWin on XWayland) may refuse the request or take focus back at any
        // moment, so the positive check runs only in CI, where Xvfb has no window manager.
        let focused = window.focus()
        if ProcessInfo.processInfo.environment["CI"] != nil {
            #expect(focused)
            #expect(capture.hasFocus(found))
        }
        #expect(!capture.hasFocus(.init(id: 0x7fff_fff0, width: 1, height: 1)))
        #expect(capture.isNumLockOn() != nil)
    }

    @Test func failsOnAWindowThatIsGone() throws {
        let capture = try X11Capture()
        #expect(throws: X11Capture.Failure.windowUnavailable) {
            try capture.grab(.init(id: 0x7fff_fff0, width: 10, height: 10)) { _ in () }
        }
    }

    /// The Linux strip fixture as BGRX bytes.
    func fixture() throws -> (width: Int, height: Int, bytes: [UInt8]) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../StripKitTests/Fixtures/ingame-strip-linux.png")
        let image = try #require(try PNG.Image.decompress(path: url.path))
        var bytes: [UInt8] = []
        for p in image.unpack(as: PNG.RGBA<UInt8>.self) { bytes += [p.b, p.g, p.r, 255] }
        return (image.size.x, image.size.y, bytes)
    }
}

/// A black, mapped test window with a WM_CLASS, on its own connection.
final class TestWindow {
    let connection: OpaquePointer
    let id: xcb_window_t
    let depth: UInt8

    init(width: UInt16, height: UInt16, wmClass: String) throws {
        let c = try #require(xcb_connect(nil, nil))
        connection = c
        let screen = try #require(xcb_setup_roots_iterator(xcb_get_setup(c)).data).pointee
        depth = screen.root_depth
        id = xcb_generate_id(c)
        let mask = XCB_CW_BACK_PIXEL.rawValue | XCB_CW_EVENT_MASK.rawValue
        let values: [UInt32] = [screen.black_pixel, XCB_EVENT_MASK_EXPOSURE.rawValue]
        xcb_create_window(
            c, UInt8(XCB_COPY_FROM_PARENT), id, screen.root, 0, 0, width, height, 0,
            UInt16(XCB_WINDOW_CLASS_INPUT_OUTPUT.rawValue), screen.root_visual, mask, values)
        let value = Array("\(wmClass)\0\(wmClass)\0".utf8)
        xcb_change_property(
            c, UInt8(XCB_PROP_MODE_REPLACE.rawValue), id, xcb_atom_t(XCB_ATOM_WM_CLASS.rawValue),
            xcb_atom_t(XCB_ATOM_STRING.rawValue), 8, UInt32(value.count), value)
        xcb_map_window(c, id)
        xcb_flush(c)
        try waitForExpose()
    }

    deinit {
        xcb_destroy_window(connection, id)
        xcb_disconnect(connection)
    }

    /// Asks for keyboard focus, and returns whether the window has it afterwards.
    @discardableResult func focus() -> Bool {
        xcb_set_input_focus(connection, UInt8(XCB_INPUT_FOCUS_PARENT.rawValue), id, xcb_timestamp_t(XCB_CURRENT_TIME))
        guard let reply = xcb_get_input_focus_reply(connection, xcb_get_input_focus(connection), nil) else { return false }
        defer { free(reply) }
        return reply.pointee.focus == id
    }

    /// Draws BGRX pixels at (x, y) and waits until the server has done it.
    func draw(_ image: (width: Int, height: Int, bytes: [UInt8]), x: Int16, y: Int16) throws {
        let gc = xcb_generate_id(connection)
        xcb_create_gc(connection, gc, id, 0, nil)
        xcb_put_image(
            connection, UInt8(XCB_IMAGE_FORMAT_Z_PIXMAP.rawValue), id, gc, UInt16(image.width),
            UInt16(image.height), x, y, 0, depth, UInt32(image.bytes.count), image.bytes)
        xcb_free_gc(connection, gc)
        free(xcb_get_input_focus_reply(connection, xcb_get_input_focus(connection), nil))
    }

    private func waitForExpose() throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let event = xcb_poll_for_event(connection) {
                defer { free(event) }
                if event.pointee.response_type & 0x7f == UInt8(XCB_EXPOSE) { return }
            } else {
                usleep(10_000)
            }
        }
        Issue.record("the test window was never exposed")
    }
}
