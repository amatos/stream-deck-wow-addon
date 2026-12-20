import DeckCairo
import DeckLink
import Dispatch
import Foundation
import IconKit
import StripKit
import UInputKeys
import X11Capture

/// Joins the pieces: captures WoW's window, decodes the strip, extracts icons, renders key
/// images for the plugin and sends the plugin's key presses to WoW. All state is confined to
/// `queue`; rendering and icon extraction run on their own queues.
final class Helper: @unchecked Sendable {
    static let framesPerSecond = 20.0
    /// Seconds between looks for the X display, WoW's window and its install.
    static let lookInterval = 2.0

    static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wowbars-helper/icons", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "wowbars-helper")
    private let renderQueue = DispatchQueue(label: "wowbars-helper.render", qos: .userInitiated)
    private let iconQueue = DispatchQueue(label: "wowbars-helper.icons", qos: .utility)
    private let server: DeckServer
    private var timer: DispatchSourceTimer?

    private var capture: X11Capture?
    private var window: X11Capture.Window?
    private var lastLook = -Double.infinity
    private let tracker = StripTracker()
    private var status = StripTracker.Status.searching
    private var feed = KeyFeed()
    private var store: IconStore?
    private var lastInstallLook = -Double.infinity
    private var icons: [Int: RGBAImage] = [:]
    private var requestedIcons: Set<Int> = []
    private var keyboard: VirtualKeyboard?
    private var lastNote: String?

    /// With a secret, network mode: plugins on other computers may connect if they know it.
    init(secret: DeckSecret?) {
        server = DeckServer(host: secret == nil ? "127.0.0.1" : DeckServer.anyAddress, secret: secret, callbackQueue: queue)
    }

    func start() {
        server.onPress = { [weak self] slot in self?.press(slot: slot) }
        server.onClientsChanged = { logLine("Stream Deck plugins connected: \($0)") }
        server.onNotice = { logLine($0) }
        server.start()
        queue.async { [self] in
            // The desktop takes a moment to pick up a new input device, so create it up front.
            makeKeyboard()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1 / Self.framesPerSecond)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        server.stop()
    }

    private static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1e9
    }

    // MARK: Queue-confined

    private func tick() {
        let now = Self.now()
        if now - lastLook >= Self.lookInterval {
            lastLook = now
            lookForWindow()
        }
        if let capture, let window {
            do {
                _ = try capture.grab(window) { tracker.process($0, now: now) }
            } catch {
                logLine("Lost WoW's window (\(error))")
                self.window = nil
            }
        }
        let status = tracker.status(at: now)
        if status != self.status {
            self.status = status
            logLine("Strip: \(status)")
        }
        if store == nil, tracker.frame != nil, now - lastInstallLook >= Self.lookInterval {
            lastInstallLook = now
            findInstall()
        }
        requestIcons()
        render()
    }

    private func lookForWindow() {
        if capture == nil {
            do {
                capture = try X11Capture()
                logLine("Connected to the X display")
            } catch {
                note("No X display (\(error)); is DISPLAY set?")
                return
            }
        }
        let found = capture?.findWindow()
        guard found != window else { return }
        if let found {
            logLine("Capturing WoW's window 0x\(String(found.id, radix: 16)), \(found.width)×\(found.height)")
        } else {
            logLine("WoW's window is gone")
        }
        window = found
    }

    private func findInstall() {
        guard let install = WoWInstall.locate(appBundle: WineClient.executable()) else {
            note("Can't find the WoW install of the running client yet, so keys have no icons")
            return
        }
        store = IconStore(install: install, cacheRoot: Self.cacheRoot)
        logLine("Icons come from \(install.root.path) (\(install.product) \(install.version))")
    }

    /// Extracts icons not asked for before. One that can't be read stays requested, so it isn't
    /// retried (IconStore remembers the failure too).
    private func requestIcons() {
        guard let store, let frame = tracker.frame else { return }
        for id in Set(frame.slots.map(\.iconID)) where id > 0 && !requestedIcons.contains(id) {
            requestedIcons.insert(id)
            iconQueue.async { [self] in
                guard let image = store.image(for: id) else { return }
                queue.async { [self] in icons[id] = image }
            }
        }
    }

    private func render() {
        let changes = feed.changes(connected: status == .connected, frame: tracker.frame) { icons[$0] != nil }
        for (slot, face) in changes {
            let icon = icons[face.iconID]
            renderQueue.async { [server] in
                do {
                    server.update(slot: slot, image: try KeyRenderer.dataURL(face, icon: icon))
                } catch {
                    logLine("Couldn't render key \(slot): \(error)")
                }
            }
        }
    }

    /// Sends a slot's binding. The events take about 60 ms, which delays the next capture by
    /// a frame at most.
    private func press(slot: Int) {
        let focused = window.map { capture?.hasFocus($0) ?? false } ?? false
        let plan = KeyPress.plan(
            slot: slot, hasWindow: window != nil, focused: focused, numLockOn: focused ? capture?.isNumLockOn() : nil)
        guard case .send(let events) = plan else {
            logLine("Key for slot \(slot) not sent: \(plan.refusal ?? "")")
            return
        }
        guard let keyboard else {
            // Keys sent the moment the device appears may be lost, so this press is dropped.
            if makeKeyboard() { logLine("Key for slot \(slot) not sent: the keyboard is new, press again") }
            return
        }
        do {
            try keyboard.send(events)
        } catch {
            logLine("Key for slot \(slot) not sent: \(error)")
        }
    }

    @discardableResult
    private func makeKeyboard() -> Bool {
        do {
            keyboard = try VirtualKeyboard()
            logLine("Virtual keyboard ready")
            return true
        } catch let failure as VirtualKeyboard.Failure {
            logLine("Can't create the virtual keyboard on /dev/uinput: \(failure.description). See docs/building-on-linux.md.")
        } catch {
            logLine("Can't create the virtual keyboard on /dev/uinput: \(error)")
        }
        return false
    }

    /// Logs a message unless it repeats the last note, for conditions rechecked every look.
    private func note(_ message: String) {
        guard message != lastNote else { return }
        lastNote = message
        logLine(message)
    }
}

/// Writes a line to standard error, which systemd sends to the journal.
func logLine(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
