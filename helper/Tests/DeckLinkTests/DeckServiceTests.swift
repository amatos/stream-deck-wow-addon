import Testing

@testable import DeckLink

@Suite struct DeckServiceTests {
    @Test func namesTheHost() {
        #expect(DeckService.instanceName(host: "deck-pc") == "WoW Bars Helper on deck-pc")
    }

    @Test func usesTheComputersNameWithoutADomain() throws {
        let name = try #require(DeckService.hostName())
        #expect(!name.isEmpty && !name.contains("."))
    }

    @Test func fitsADNSLabelWithoutSplittingCharacters() {
        let long = DeckService.instanceName(host: String(repeating: "é", count: 40))
        #expect(long.utf8.count <= 63)
        #expect(long.utf8.count >= 62)
        #expect(long.hasSuffix("é"))
    }
}
