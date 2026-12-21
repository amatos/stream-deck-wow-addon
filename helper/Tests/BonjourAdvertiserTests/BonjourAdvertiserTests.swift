import DeckLink
import Foundation
import Testing
import dnssd

@testable import BonjourAdvertiser

/// Collects notices from the advertiser's queue.
final class Notices: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func put(_ item: String) { lock.withLock { items.append(item) } }

    /// Waits up to 10 s for a notice that contains `text`.
    func wait(for text: String) async -> String? {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let found = lock.withLock({ items.first { $0.contains(text) } }) { return found }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }
}

@Suite struct BonjourAdvertiserTests {
    @Test func encodesTheTXTRecord() {
        #expect(BonjourAdvertiser.txtRecord(["v=2"]) == Data([3]) + Data("v=2".utf8))
        #expect(BonjourAdvertiser.txtRecord(["a", "bc"]) == Data([1, 0x61, 2, 0x62, 0x63]))
    }

    @Test func pointsToLocalNetworkSettingsWhenDenied() {
        #expect(BonjourAdvertiser.message(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)).contains("Local Network"))
        #expect(BonjourAdvertiser.message(DNSServiceErrorType(kDNSServiceErr_Unknown)).contains("-65537"))
    }

    @Test func advertisesUnderTheHelpersName() async throws {
        // An unused port, so the test can't be mistaken for a running helper.
        let advertiser = BonjourAdvertiser(port: 9)
        let notices = Notices()
        advertiser.onNotice = { notices.put($0) }
        advertiser.start()
        defer { advertiser.stop() }
        let notice = try #require(await notices.wait(for: "Advertising"))
        #expect(notice.contains(DeckService.instanceName(host: try #require(DeckService.hostName()))))
    }
}
