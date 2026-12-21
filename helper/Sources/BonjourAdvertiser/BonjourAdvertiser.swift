import DeckLink
import Foundation
import dnssd

/// Advertises the macOS helper on the local network over mDNS / DNS-SD, through the system's
/// mDNSResponder (docs/deck-protocol-v2.md §2), so the Stream Deck plugin on another computer
/// can find it.
///
/// If another computer already advertises the name, mDNSResponder picks the next one
/// ("… (2)"). Callbacks, and `onNotice`, run on the advertiser's own queue.
public final class BonjourAdvertiser: @unchecked Sendable {
    /// Messages for the user: where the helper is advertised, or why it isn't.
    public var onNotice: (@Sendable (String) -> Void)?

    let port: UInt16
    private let queue = DispatchQueue(label: "BonjourAdvertiser")
    private var service: DNSServiceRef?  // Confined to `queue`.

    public init(port: UInt16) {
        self.port = port
    }

    deinit {
        stop()
    }

    public func start() {
        queue.sync {
            guard service == nil else { return }
            let name = DeckService.instanceName(host: DeckService.hostName() ?? "this Mac")
            let txt = Self.txtRecord(DeckService.txt)
            var ref: DNSServiceRef?
            let error = txt.withUnsafeBytes { bytes in
                DNSServiceRegister(
                    &ref, 0, 0, name, DeckService.type, nil, nil, port.bigEndian, UInt16(bytes.count), bytes.baseAddress,
                    { _, flags, error, name, _, _, me in
                        BonjourAdvertiser.from(me).registered(flags: flags, error: error, name: name)
                    }, Unmanaged.passUnretained(self).toOpaque())
            }
            guard error == kDNSServiceErr_NoError, let ref else {
                notice(Self.message(error))
                return
            }
            DNSServiceSetDispatchQueue(ref, queue)
            service = ref
        }
    }

    /// Withdraws the advertisement.
    public func stop() {
        queue.sync {
            if let service { DNSServiceRefDeallocate(service) }
            service = nil
        }
    }

    /// A TXT record: each string as one length byte and its UTF-8 bytes.
    static func txtRecord(_ strings: [String]) -> Data {
        strings.reduce(into: Data()) { record, string in
            let bytes = Data(string.utf8.prefix(255))
            record.append(UInt8(bytes.count))
            record.append(bytes)
        }
    }

    static func message(_ error: DNSServiceErrorType) -> String {
        if error == kDNSServiceErr_PolicyDenied {
            return "Couldn't advertise on the network: macOS denied Local Network access. Turn it on for WoW Bars Helper "
                + "in System Settings > Privacy & Security > Local Network."
        }
        return "Couldn't advertise on the network (DNS-SD error \(error))."
    }

    // MARK: On `queue`

    private func registered(flags: DNSServiceFlags, error: DNSServiceErrorType, name: UnsafePointer<CChar>?) {
        guard error == kDNSServiceErr_NoError else {
            notice(Self.message(error))
            return
        }
        guard flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, let name else { return }
        notice("Advertising this helper on the network as \"\(String(cString: name))\"")
    }

    private static func from(_ pointer: UnsafeMutableRawPointer?) -> BonjourAdvertiser {
        Unmanaged<BonjourAdvertiser>.fromOpaque(pointer!).takeUnretainedValue()
    }

    private func notice(_ text: String) {
        onNotice?(text)
    }
}
