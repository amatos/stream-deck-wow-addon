import CAvahi
import Foundation

/// Advertises the helper on the local network over mDNS / DNS-SD, through the Avahi daemon
/// (docs/deck-protocol-v2.md §2), so the Stream Deck plugin on another computer can find it.
///
/// Avahi is optional: if its daemon isn't running, the advertiser says so through `onNotice`
/// and waits for it, and plugins can still connect by host name or IP address. Avahi's
/// callbacks run on its own thread; `onNotice` is called there too.
public final class AvahiAdvertiser: @unchecked Sendable {
    public static let serviceType = "_wowbars._tcp"
    public static let txt = ["v=2"]

    /// Messages for the user: where the helper is advertised, or why it isn't.
    public var onNotice: (@Sendable (String) -> Void)?

    let port: UInt16
    private var poll: OpaquePointer?
    // Touched only on Avahi's thread once the poll runs, and in `stop()` after it has stopped.
    private var client: OpaquePointer?
    private var group: OpaquePointer?
    private var name: String?
    private var saidNotRunning = false

    public init(port: UInt16) {
        self.port = port
    }

    deinit {
        stop()
    }

    public func start() {
        guard poll == nil, let poll = avahi_threaded_poll_new() else { return }
        self.poll = poll
        connect()
        avahi_threaded_poll_start(poll)
    }

    /// Withdraws the advertisement.
    public func stop() {
        guard let poll else { return }
        avahi_threaded_poll_stop(poll)
        disconnect()
        avahi_threaded_poll_free(poll)
        self.poll = nil
    }

    /// The instance name for a host: "WoW Bars Helper on <host>", cut to the 63 bytes a DNS
    /// label allows, without splitting a character.
    static func instanceName(host: String) -> String {
        var name = "WoW Bars Helper on \(host)"
        while name.utf8.count > 63 { name.removeLast() }
        return name
    }

    /// The computer's own name, without a domain. Avahi's host name can differ: after a clash
    /// on the network it becomes "name-2" and so on, which the user wouldn't recognise.
    static func hostName() -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self).split(separator: ".").first.map(String.init) ?? ""
        return name.isEmpty ? nil : name
    }

    // MARK: Avahi callbacks (on Avahi's thread)

    /// Creates the client. With NO_FAIL it waits for the daemon if it isn't running.
    private func connect() {
        var error: Int32 = 0
        client = avahi_client_new(
            avahi_threaded_poll_get(poll), AVAHI_CLIENT_NO_FAIL,
            { client, state, me in AvahiAdvertiser.from(me).clientChanged(client, state) }, me, &error)
        if client == nil { notice("Couldn't advertise on the network: \(Self.message(error))") }
    }

    private func disconnect() {
        if let client { avahi_client_free(client) }  // Also frees the entry group.
        client = nil
        group = nil
    }

    private func clientChanged(_ client: OpaquePointer?, _ state: AvahiClientState) {
        guard let client else { return }
        switch state {
        case AVAHI_CLIENT_S_RUNNING:
            saidNotRunning = false
            publish(client)
        case AVAHI_CLIENT_S_COLLISION, AVAHI_CLIENT_S_REGISTERING:
            // The host name changed or clashed: Avahi calls back with RUNNING when it's settled.
            if let group { avahi_entry_group_reset(group) }
        case AVAHI_CLIENT_CONNECTING:
            if !saidNotRunning {
                saidNotRunning = true
                notice(
                    "Avahi isn't running, so Stream Decks on other computers won't find this helper by "
                        + "themselves. Type this computer's name or IP address in the plugin instead.")
            }
        case AVAHI_CLIENT_FAILURE:
            let error = avahi_client_errno(client)
            guard error == Int32(AVAHI_ERR_DISCONNECTED) else {
                notice("Couldn't advertise on the network: \(Self.message(error))")
                return
            }
            // The daemon went away: start again, and wait for it to come back.
            disconnect()
            connect()
        default:
            break
        }
    }

    private func publish(_ client: OpaquePointer) {
        if group == nil {
            group = avahi_entry_group_new(
                client, { group, state, me in AvahiAdvertiser.from(me).groupChanged(group, state) }, me)
        }
        guard let group else {
            notice("Couldn't advertise on the network: \(Self.message(avahi_client_errno(client)))")
            return
        }
        guard avahi_entry_group_is_empty(group) != 0 else { return }
        let name = name ?? Self.instanceName(host: Self.hostName() ?? String(cString: avahi_client_get_host_name(client)))
        self.name = name
        let txt = Self.txt.reversed().reduce(nil as UnsafeMutablePointer<AvahiStringList>?) { avahi_string_list_add($0, $1) }
        defer { avahi_string_list_free(txt) }
        let error = avahi_entry_group_add_service_strlst(
            group, AvahiIfIndex(AVAHI_IF_UNSPEC), AvahiProtocol(AVAHI_PROTO_UNSPEC), AvahiPublishFlags(0),
            name, Self.serviceType, nil, nil, port, txt)
        if error == Int32(AVAHI_ERR_COLLISION) {
            rename(group)
        } else if error < 0 {
            notice("Couldn't advertise on the network: \(Self.message(error))")
        } else if avahi_entry_group_commit(group) < 0 {
            notice("Couldn't advertise on the network: \(Self.message(avahi_client_errno(client)))")
        }
    }

    private func groupChanged(_ group: OpaquePointer?, _ state: AvahiEntryGroupState) {
        guard let group else { return }
        switch state {
        case AVAHI_ENTRY_GROUP_ESTABLISHED:
            notice("Advertising this helper on the network as \"\(name ?? "")\"")
        case AVAHI_ENTRY_GROUP_COLLISION:
            rename(group)
        case AVAHI_ENTRY_GROUP_FAILURE:
            let error = avahi_client_errno(avahi_entry_group_get_client(group))
            notice("Couldn't advertise on the network: \(Self.message(error))")
        default:
            break
        }
    }

    /// Another service has the name: take Avahi's next one ("… #2") and publish again.
    private func rename(_ group: OpaquePointer) {
        guard let name, let next = avahi_alternative_service_name(name) else { return }
        self.name = String(cString: next)
        avahi_free(next)
        avahi_entry_group_reset(group)
        if let client = avahi_entry_group_get_client(group) { publish(client) }
    }

    // MARK: Helpers

    private var me: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private static func from(_ pointer: UnsafeMutableRawPointer?) -> AvahiAdvertiser {
        Unmanaged<AvahiAdvertiser>.fromOpaque(pointer!).takeUnretainedValue()
    }

    private static func message(_ error: Int32) -> String {
        String(cString: avahi_strerror(error))
    }

    private func notice(_ text: String) {
        onNotice?(text)
    }
}
