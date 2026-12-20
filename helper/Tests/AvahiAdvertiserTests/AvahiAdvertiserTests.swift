import Foundation
import Testing

@testable import AvahiAdvertiser

/// Collects notices from Avahi's thread.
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

@Suite struct InstanceNameTests {
    @Test func namesTheHost() {
        #expect(AvahiAdvertiser.instanceName(host: "deck-pc") == "WoW Bars Helper on deck-pc")
    }

    @Test func usesTheComputersNameWithoutADomain() throws {
        let name = try #require(AvahiAdvertiser.hostName())
        #expect(!name.isEmpty && !name.contains("."))
    }

    @Test func fitsADNSLabelWithoutSplittingCharacters() {
        let long = AvahiAdvertiser.instanceName(host: String(repeating: "é", count: 40))
        #expect(long.utf8.count <= 63)
        #expect(long.utf8.count >= 62)
        #expect(long.hasSuffix("é"))
    }
}

/// Needs a running Avahi daemon; skipped without one (as in CI's container).
@Suite(
    .serialized,
    .enabled(if: FileManager.default.fileExists(atPath: "/run/avahi-daemon/socket"), "needs avahi-daemon"))
struct AvahiAdvertiserLiveTests {
    @Test func advertisesAndRenamesOnAClash() async throws {
        // Unused ports, so the test can't be mistaken for a running helper. They differ: mDNS
        // treats two identical services from one host as one, not as a clash.
        let first = AvahiAdvertiser(port: 9)
        let second = AvahiAdvertiser(port: 13)
        let a = Notices()
        let b = Notices()
        first.onNotice = { a.put($0) }
        second.onNotice = { b.put($0) }
        first.start()
        let name = try #require(await a.wait(for: "Advertising"))
        second.start()
        let renamed = try #require(await b.wait(for: "Advertising"))
        #expect(renamed != name)
        #expect(renamed.contains(" #2"))
        second.stop()
        first.stop()
    }
}
