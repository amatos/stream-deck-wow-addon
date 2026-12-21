import AppKit
import ApplicationServices
import Combine
import DeckLink
import HelperNetwork
import StripKit
import os

/// Where the app shows itself. Stored in user defaults.
enum Presentation: String, CaseIterable, Identifiable {
    case dock
    case menuBar

    var id: String { rawValue }
    var label: String { self == .dock ? "Dock" : "Menu bar" }

    static let defaultsKey = "presentation"

    static var stored: Presentation {
        get { Presentation(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .dock }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") }
    }

    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) { open("Privacy_Accessibility") }
    }

    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Messages from the Stream Deck server and the mDNS advertiser also go to the unified log.
private let deckLog = Logger(subsystem: "cc.matos.streamdeck.wowbars.helper", category: "deck")

/// State shown in the window. Main thread only.
final class Model: ObservableObject {
    @Published var snapshot = CaptureSnapshot() {
        didSet {
            requestIcons()
            deckFeed.update(snapshot: snapshot, icons: icons)
        }
    }
    @Published var icons: [Int: NSImage] = [:] {
        didSet { deckFeed.update(snapshot: snapshot, icons: icons) }
    }
    @Published var deckClients = 0
    let deckHost = DeckHost()
    lazy var deckFeed = DeckFeed(host: deckHost)
    let network = NetworkSettings()
    /// "Allow a Stream Deck on another computer", as the switch shows it.
    @Published private(set) var networkEnabled = false
    /// The secret's words while network mode is on.
    @Published private(set) var networkSecret: String?
    /// True while the secret is read or created.
    @Published private(set) var networkBusy = false
    /// The latest message from the server or the advertiser.
    @Published private(set) var deckNotice: String?
    let iconLoader = IconLoader()
    @Published var screenRecording = Permissions.screenRecording
    @Published var accessibility = Permissions.accessibility
    @Published var presentation = Presentation.stored {
        didSet {
            Presentation.stored = presentation
            onPresentationChange?(presentation)
        }
    }

    @Published var lastKeyMessage = "Click a slot to press its key in WoW."

    var onPresentationChange: ((Presentation) -> Void)?
    let keySender = KeySender()
    private var timer: Timer?

    /// Starts the Stream Deck server; plugin key presses go to WoW without activating it.
    func startDeck() {
        deckHost.onPress = { [weak self] slot in self?.keySender.press(slot: slot, activate: false) }
        deckHost.onClientsChanged = { [weak self] in self?.deckClients = $0 }
        deckHost.onNotice = { [weak self] text in
            deckLog.notice("\(text, privacy: .public)")
            self?.deckNotice = text
        }
        applyNetwork(network.enabled, newSecret: false)
        deckFeed.update(snapshot: snapshot, icons: icons)
    }

    /// Turns network mode on or off, from the switch.
    func setNetwork(_ on: Bool) {
        guard !networkBusy, on != networkEnabled else { return }
        applyNetwork(on, newSecret: false)
    }

    /// Replaces the secret. Paired plugins disconnect until they have the new words.
    func replaceSecret() {
        guard !networkBusy, networkEnabled else { return }
        applyNetwork(true, newSecret: true)
    }

    /// Serves this computer only, or also the network with the secret, read or created off the
    /// main thread because creating one takes a noticeable fraction of a second.
    private func applyNetwork(_ on: Bool, newSecret: Bool) {
        deckNotice = nil
        guard on else {
            network.enabled = false
            networkEnabled = false
            networkSecret = nil
            deckHost.start(secret: nil)
            return
        }
        networkEnabled = true
        networkBusy = true
        let settings = network
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { newSecret ? try settings.newSecret() : try settings.secret() }
            DispatchQueue.main.async {
                self?.networkApplied(result, newSecret: newSecret)
            }
        }
    }

    private func networkApplied(_ result: Result<DeckSecret, Error>, newSecret: Bool) {
        networkBusy = false
        switch result {
        case .success(let secret):
            network.enabled = true
            networkSecret = secret.words
            deckHost.start(secret: secret)
        case .failure(let error) where newSecret:
            // The old secret still works: keep serving with it.
            deckNotice = "Couldn't replace the secret in the keychain: \(error)"
        case .failure(let error):
            // Stays on in user defaults, so the next launch tries again.
            networkEnabled = false
            networkSecret = nil
            deckHost.start(secret: nil)
            deckNotice = "Can't let other computers connect: couldn't read or create the secret in the keychain (\(error))."
            deckLog.error("\(self.deckNotice ?? "", privacy: .public)")
        }
    }

    func startIcons() {
        iconLoader.onLoad = { [weak self] id, image in self?.icons[id] = image }
        requestIcons()
    }

    private func requestIcons() {
        guard let frame = snapshot.frame else { return }
        if iconLoader.store == nil { iconLoader.prepare(appBundle: KeySender.wowApp()?.bundleURL) }
        iconLoader.request(frame.slots.map(\.iconID).filter { icons[$0] == nil })
    }

    /// Debug: presses a slot's key in WoW, bringing WoW to the front first.
    func press(slot: Int) {
        switch keySender.press(slot: slot, activate: true) {
        case .sent(let name):
            let (bar, button) = Spec.barButton(slot: slot) ?? (0, 0)
            lastKeyMessage = "Sent \(name) to WoW (bar \(bar), button \(button))."
        case .noAccessibility:
            lastKeyMessage = "Grant Accessibility permission first."
        case .noWoW:
            lastKeyMessage = "WoW is not running."
        case .badSlot:
            lastKeyMessage = "No key for that slot."
        }
    }

    func startPolling(onScreenRecordingGranted: @escaping () -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let granted = Permissions.screenRecording
            if granted && !self.screenRecording { onScreenRecordingGranted() }
            if granted != self.screenRecording { self.screenRecording = granted }
            let ax = Permissions.accessibility
            if ax != self.accessibility { self.accessibility = ax }
        }
    }
}
