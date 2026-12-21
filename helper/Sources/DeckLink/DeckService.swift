import Foundation

/// How the helper advertises itself over mDNS / DNS-SD in network mode
/// (docs/deck-protocol-v2.md §2). Shared by the Avahi (Linux) and Bonjour (macOS) advertisers.
public enum DeckService {
    public static let type = "_wowbars._tcp"
    public static let txt = ["v=2"]

    /// The instance name for a host: "WoW Bars Helper on <host>", cut to the 63 bytes a DNS
    /// label allows, without splitting a character.
    public static func instanceName(host: String) -> String {
        var name = "WoW Bars Helper on \(host)"
        while name.utf8.count > 63 { name.removeLast() }
        return name
    }

    /// The computer's own name, without a domain. The name mDNS uses can differ: after a clash
    /// on the network it becomes "name-2" and so on, which the user wouldn't recognise.
    public static func hostName() -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self).split(separator: ".").first.map(String.init) ?? ""
        return name.isEmpty ? nil : name
    }
}
