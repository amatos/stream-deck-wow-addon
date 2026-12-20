import CUInput
import Foundation
import StripKit

/// A virtual keyboard on /dev/uinput. The compositor treats it like a real one, so its keys go
/// to the focused window, through XWayland and Wine to WoW. Needs write access to /dev/uinput
/// (see docs/building-on-linux.md).
public final class VirtualKeyboard {
    public struct Failure: Error, Equatable {
        public var errno: Int32
        public var description: String { String(cString: strerror(errno)) }
    }

    private let fd: Int32

    /// Creates the keyboard. The desktop takes a moment to pick up a new input device, so
    /// create it once, well before the first key.
    public init(path: String = "/dev/uinput", name: String = "WoW Bars Helper", keys: [UInt16] = LinuxKeyMap.allKeys)
        throws
    {
        let fd = cuinput_create_keyboard(path, name, keys, Int32(keys.count))
        guard fd >= 0 else { throw Failure(errno: -fd) }
        self.fd = fd
    }

    deinit { cuinput_destroy(fd) }

    /// Sends key events in order, with a short pause after each so Wine sees every change.
    public func send(_ events: [LinuxKeyMap.Event], pause: TimeInterval = 0.008) throws {
        for event in events {
            let result = cuinput_key(fd, event.code, event.down ? 1 : 0)
            guard result == 0 else { throw Failure(errno: -result) }
            Thread.sleep(forTimeInterval: pause)
        }
    }
}
