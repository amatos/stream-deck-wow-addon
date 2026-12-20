import DeckLink
import Foundation
import IconKit
import PNG
import StripKit
import Testing

@testable import DeckCairo

// The same checks as DeckKitTests' KeyRendererTests, so both renderers keep the same look.

extension RGBAImage {
    func at(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let p = pixel(x, y)
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
}

/// A solid orange 64x64 test icon.
func orangeIcon() -> RGBAImage {
    RGBAImage(width: 64, height: 64, pixels: Array(repeating: [255, 128, 0, 255], count: 64 * 64).flatMap { $0 })
}

func face(_ slot: SlotState?, connected: Bool = true, loaded: Bool = true) -> KeyFace {
    KeyFace(connected: connected, slot: slot, iconLoaded: loaded)
}

@Suite struct KeyRendererTests {
    let usable = SlotState(iconID: 1, hasAction: true, usable: true)

    @Test func rendersAt144Pixels() {
        let img = KeyRenderer.render(face(usable), icon: orangeIcon())
        #expect(img.width == 144 && img.height == 144 && img.pixels.count == 144 * 144 * 4)
    }

    @Test func emptySlotIsBlack() {
        #expect(KeyRenderer.render(face(nil), icon: nil).at(72, 72) == (0, 0, 0))
    }

    @Test func usableSlotShowsTheIconToTheEdges() {
        let img = KeyRenderer.render(face(usable), icon: orangeIcon())
        for (x, y) in [(72, 72), (0, 0), (143, 143)] {
            let (r, g, b) = img.at(x, y)
            #expect(r > 240 && (110...150).contains(g) && b < 15)
        }
    }

    @Test func unusableSlotIsGreyAndDark() {
        var slot = usable
        slot.usable = false
        let (r, g, b) = KeyRenderer.render(face(slot), icon: orangeIcon()).at(72, 72)
        #expect(abs(r - g) < 6 && abs(g - b) < 6)
        #expect(r < 120)
        // DeckKit dims this orange to grey 91; stay within a few levels of it.
        #expect((87...95).contains(r))
    }

    @Test func noManaIsTintedBlue() {
        var slot = usable
        slot.usable = false
        slot.noMana = true
        let (r, _, b) = KeyRenderer.render(face(slot), icon: orangeIcon()).at(72, 72)
        #expect(b > 90)
        #expect(r < 200)
    }

    @Test func glowDrawsAGoldBorder() {
        var slot = usable
        slot.glow = true
        let (r, g, b) = KeyRenderer.render(face(slot), icon: orangeIcon()).at(5, 72)
        #expect(r > 240 && g > 190 && b < 80)
        #expect(KeyRenderer.render(face(usable), icon: orangeIcon()).at(5, 72).1 < 150)
    }

    @Test func countIsDrawnBottomRightWithAnOutline() {
        var slot = usable
        slot.hasCount = true
        slot.count = 8
        let img = KeyRenderer.render(face(slot), icon: orangeIcon())
        var white = 0
        var black = 0
        for y in 90..<140 {
            for x in 90..<140 {
                switch img.at(x, y) {
                case (255, 255, 255): white += 1
                case (0, 0, 0): black += 1
                default: break
                }
            }
        }
        #expect(white > 40)
        #expect(black > 40)
        #expect(KeyRenderer.render(face(usable), icon: nil).at(120, 120) != (255, 255, 255))
    }

    @Test func missingIconShowsAPlaceholder() {
        let (r, g, b) = KeyRenderer.render(face(usable, loaded: false), icon: nil).at(72, 72)
        #expect(r > 30 && r < 60 && abs(r - g) < 5 && b >= g)
    }

    @Test func disconnectedKeysAreFaded() {
        let (r, _, _) = KeyRenderer.render(face(usable, connected: false), icon: orangeIcon()).at(72, 72)
        #expect(r < 90)
    }

    @Test func producesAPNGDataURL() throws {
        let url = try KeyRenderer.dataURL(face(usable), icon: orangeIcon())
        #expect(url.hasPrefix("data:image/png;base64,"))
        let data = try #require(Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))))
        var source = Source(bytes: [UInt8](data))
        let image = try PNG.Image.decompress(stream: &source)
        #expect(image.size == (x: 144, y: 144))
    }

    struct Source: PNG.BytestreamSource {
        let bytes: [UInt8]
        var offset = 0
        mutating func read(count: Int) -> [UInt8]? {
            guard offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return Array(bytes[offset..<(offset + count)])
        }
    }
}
