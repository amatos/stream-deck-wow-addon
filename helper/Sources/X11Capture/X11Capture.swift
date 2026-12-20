import CXCB
import Foundation
import StripKit

/// Captures a window's pixels on X11, including XWayland, where WoW runs under Wine.
///
/// Frames are copied through the MIT-SHM extension into memory shared with the X server, so a
/// grab costs one round trip and no socket copy. The pixels are 32-bit little-endian BGRX, the
/// layout StripKit's `BGRAPixels` already reads.
public final class X11Capture {
    public enum Failure: Error, Equatable {
        /// No X display (DISPLAY unset, or the server refused the connection).
        case noDisplay
        /// The server lacks MIT-SHM.
        case noSharedMemory
        /// The window's pixels aren't 32 bits per pixel, least significant byte first.
        case unsupportedFormat(depth: Int, bitsPerPixel: Int)
        /// The window is gone, unmapped or can't be read.
        case windowUnavailable
        /// The shared memory segment couldn't be created or attached.
        case sharedMemory(errno: Int32)
    }

    /// A top-level window found by its class.
    public struct Window: Equatable, Sendable {
        public var id: UInt32
        public var width: Int
        public var height: Int
    }

    private let connection: OpaquePointer
    private let root: xcb_window_t
    private var segment: (id: xcb_shm_seg_t, shmid: Int32, address: UnsafeMutableRawPointer, size: Int)?

    /// Connects to `display`, or to $DISPLAY when nil.
    public init(display: String? = nil) throws {
        guard let c = xcb_connect(display, nil), xcb_connection_has_error(c) == 0 else { throw Failure.noDisplay }
        connection = c
        guard let screen = xcb_setup_roots_iterator(xcb_get_setup(c)).data else {
            xcb_disconnect(c)
            throw Failure.noDisplay
        }
        root = screen.pointee.root
        let shm = xcb_shm_query_version_reply(c, xcb_shm_query_version(c), nil)
        defer { free(shm) }
        guard shm != nil else {
            xcb_disconnect(c)
            throw Failure.noSharedMemory
        }
    }

    deinit {
        releaseSegment()
        xcb_disconnect(connection)
    }

    /// The largest viewable window whose WM_CLASS instance or class is `wmClass` (any case).
    /// Wine names a program's windows after its .exe, so WoW's is "wow.exe".
    public func findWindow(wmClass: String = "wow.exe") -> Window? {
        var found: [Window] = []
        var pending = children(of: root)
        while let window = pending.popLast() {
            pending += children(of: window)
            guard Self.classNames(property(window, XCB_ATOM_WM_CLASS)).contains(wmClass.lowercased()),
                isViewable(window), let size = size(of: window)
            else { continue }
            found.append(Window(id: window, width: size.width, height: size.height))
        }
        return Self.largest(found)
    }

    /// Copies the window's current pixels and passes them to `body`. The pixels borrow shared
    /// memory that the next grab overwrites, so don't keep them past `body`.
    public func grab<R>(_ window: Window, _ body: (BGRAPixels) throws -> R) throws -> R {
        let bytesPerRow = window.width * 4
        let segment = try segment(size: bytesPerRow * window.height)
        let cookie = xcb_shm_get_image(
            connection, window.id, 0, 0, UInt16(window.width), UInt16(window.height), ~0,
            UInt8(XCB_IMAGE_FORMAT_Z_PIXMAP.rawValue), segment.id, 0)
        guard let reply = xcb_shm_get_image_reply(connection, cookie, nil) else { throw Failure.windowUnavailable }
        let depth = Int(reply.pointee.depth)
        free(reply)
        let bpp = bitsPerPixel(depth: depth)
        guard Self.isBGRX(depth: depth, bitsPerPixel: bpp, byteOrder: Int(xcb_get_setup(connection).pointee.image_byte_order))
        else { throw Failure.unsupportedFormat(depth: depth, bitsPerPixel: bpp) }
        let pixels = BGRAPixels(
            base: UnsafePointer(segment.address.assumingMemoryBound(to: UInt8.self)),
            width: window.width, height: window.height, bytesPerRow: bytesPerRow)
        return try body(pixels)
    }

    /// Whether Num Lock is on, from the keyboard's modifier state, or nil if it can't be read.
    /// (XWayland doesn't update the keyboard LEDs, but it does keep the modifier state.)
    public func isNumLockOn() -> Bool? {
        guard let mask = numLockMask(),
            let reply = xcb_query_pointer_reply(connection, xcb_query_pointer(connection, root), nil)
        else { return nil }
        defer { free(reply) }
        return reply.pointee.mask & mask != 0
    }

    /// The modifier bit Num Lock is mapped to (usually Mod2): the modifier whose keys include
    /// the key that produces the Num_Lock keysym.
    private func numLockMask() -> UInt16? {
        let setup = xcb_get_setup(connection)!.pointee
        let first = setup.min_keycode
        let count = UInt8(setup.max_keycode - first + 1)
        guard
            let keys = xcb_get_keyboard_mapping_reply(
                connection, xcb_get_keyboard_mapping(connection, first, count), nil)
        else { return nil }
        defer { free(keys) }
        let perKey = Int(keys.pointee.keysyms_per_keycode)
        let syms = UnsafeBufferPointer(
            start: xcb_get_keyboard_mapping_keysyms(keys), count: Int(xcb_get_keyboard_mapping_keysyms_length(keys)))
        let numLockKeys = Set(
            syms.indices.filter { syms[$0] == Self.numLockKeysym }.map { xcb_keycode_t(Int(first) + $0 / perKey) })
        guard
            let mods = xcb_get_modifier_mapping_reply(connection, xcb_get_modifier_mapping(connection), nil)
        else { return nil }
        defer { free(mods) }
        let codes = UnsafeBufferPointer(
            start: xcb_get_modifier_mapping_keycodes(mods), count: Int(xcb_get_modifier_mapping_keycodes_length(mods)))
        return Self.modifierMask(keycodes: Array(codes), perModifier: Int(mods.pointee.keycodes_per_modifier), matching: numLockKeys)
    }

    /// Whether X's keyboard focus is on `window`, inside it, or on the frame around it. Keys
    /// from the virtual keyboard go to whatever has focus, so the helper sends none otherwise.
    public func hasFocus(_ window: Window) -> Bool {
        guard let reply = xcb_get_input_focus_reply(connection, xcb_get_input_focus(connection), nil) else {
            return false
        }
        let focus = reply.pointee.focus
        free(reply)
        // None (0) and PointerRoot (1) aren't windows.
        guard focus > 1, focus != root else { return false }
        return Self.related(focus, window.id, root: root, parent: parent(of:))
    }

    // MARK: Pure helpers (tested without a display)

    /// WM_CLASS holds two NUL-terminated strings, the instance and the class. Lowercased.
    static func classNames(_ value: [UInt8]) -> [String] {
        value.split(separator: 0).map { String(decoding: $0, as: UTF8.self).lowercased() }
    }

    /// Wine creates small helper windows with the same class (an IME window, 1x1 ones).
    static func largest(_ windows: [Window]) -> Window? {
        windows.max { $0.width * $0.height < $1.width * $1.height }
    }

    static let numLockKeysym: xcb_keysym_t = 0xFF7F

    /// The mask of the first modifier (Shift, Lock, Control, Mod1...Mod5) whose keycodes include
    /// one of `matching`. The modifier map lists `perModifier` keycodes per modifier.
    static func modifierMask(keycodes: [UInt8], perModifier: Int, matching: Set<UInt8>) -> UInt16? {
        guard perModifier > 0 else { return nil }
        for modifier in 0..<8 where keycodes.count >= (modifier + 1) * perModifier {
            let slice = keycodes[(modifier * perModifier)..<((modifier + 1) * perModifier)]
            if slice.contains(where: matching.contains) { return 1 << modifier }
        }
        return nil
    }

    /// Whether `a` is `b`, or one is an ancestor of the other below the root window.
    static func related(
        _ a: UInt32, _ b: UInt32, root: UInt32, parent: (UInt32) -> UInt32?
    ) -> Bool {
        func ancestors(_ w: UInt32) -> [UInt32] {
            var chain = [w]
            while let p = parent(chain[chain.count - 1]), p != root, p != 0, chain.count < 64 { chain.append(p) }
            return chain
        }
        return ancestors(a).contains(b) || ancestors(b).contains(a)
    }

    /// BGRX in memory: depth 24 or 32 stored in 32 bits, least significant byte first.
    static func isBGRX(depth: Int, bitsPerPixel: Int, byteOrder: Int) -> Bool {
        (depth == 24 || depth == 32) && bitsPerPixel == 32 && byteOrder == Int(XCB_IMAGE_ORDER_LSB_FIRST.rawValue)
    }

    // MARK: X requests

    private func children(of window: xcb_window_t) -> [xcb_window_t] {
        guard let reply = xcb_query_tree_reply(connection, xcb_query_tree(connection, window), nil) else { return [] }
        defer { free(reply) }
        let count = Int(xcb_query_tree_children_length(reply))
        guard count > 0, let ids = xcb_query_tree_children(reply) else { return [] }
        return Array(UnsafeBufferPointer(start: ids, count: count))
    }

    private func parent(of window: xcb_window_t) -> xcb_window_t? {
        guard let reply = xcb_query_tree_reply(connection, xcb_query_tree(connection, window), nil) else { return nil }
        defer { free(reply) }
        return reply.pointee.parent
    }

    private func property(_ window: xcb_window_t, _ atom: xcb_atom_t) -> [UInt8] {
        let cookie = xcb_get_property(connection, 0, window, atom, xcb_atom_t(XCB_ATOM_STRING.rawValue), 0, 256)
        guard let reply = xcb_get_property_reply(connection, cookie, nil) else { return [] }
        defer { free(reply) }
        let length = Int(xcb_get_property_value_length(reply))
        guard length > 0, let value = xcb_get_property_value(reply) else { return [] }
        return Array(UnsafeRawBufferPointer(start: value, count: length))
    }

    private func property(_ window: xcb_window_t, _ atom: xcb_atom_enum_t) -> [UInt8] {
        property(window, xcb_atom_t(atom.rawValue))
    }

    private func isViewable(_ window: xcb_window_t) -> Bool {
        let cookie = xcb_get_window_attributes(connection, window)
        guard let reply = xcb_get_window_attributes_reply(connection, cookie, nil) else { return false }
        defer { free(reply) }
        return reply.pointee.map_state == UInt8(XCB_MAP_STATE_VIEWABLE.rawValue)
    }

    private func size(of window: xcb_window_t) -> (width: Int, height: Int)? {
        guard let reply = xcb_get_geometry_reply(connection, xcb_get_geometry(connection, window), nil) else {
            return nil
        }
        defer { free(reply) }
        return (Int(reply.pointee.width), Int(reply.pointee.height))
    }

    private func bitsPerPixel(depth: Int) -> Int {
        var formats = xcb_setup_pixmap_formats_iterator(xcb_get_setup(connection))
        while formats.rem > 0 {
            if let format = formats.data, Int(format.pointee.depth) == depth { return Int(format.pointee.bits_per_pixel) }
            xcb_format_next(&formats)
        }
        return 0
    }

    /// A shared memory segment of at least `size` bytes, attached to the server. Reused until a
    /// bigger one is needed (the window grew).
    private func segment(size: Int) throws -> (id: xcb_shm_seg_t, address: UnsafeMutableRawPointer) {
        if let s = segment, s.size >= size { return (s.id, s.address) }
        releaseSegment()
        let shmid = shmget(IPC_PRIVATE, size, IPC_CREAT | 0o600)
        guard shmid >= 0 else { throw Failure.sharedMemory(errno: errno) }
        // Marked for removal at once: the kernel frees it when the last process detaches.
        defer { shmctl(shmid, IPC_RMID, nil) }
        guard let address = shmat(shmid, nil, 0), address != UnsafeMutableRawPointer(bitPattern: -1) else {
            throw Failure.sharedMemory(errno: errno)
        }
        let id = xcb_generate_id(connection)
        if let error = xcb_request_check(connection, xcb_shm_attach_checked(connection, id, UInt32(shmid), 0)) {
            free(error)
            shmdt(address)
            throw Failure.noSharedMemory
        }
        segment = (id, shmid, address, size)
        return (id, address)
    }

    private func releaseSegment() {
        guard let s = segment else { return }
        xcb_shm_detach(connection, s.id)
        xcb_flush(connection)
        shmdt(s.address)
        segment = nil
    }
}
