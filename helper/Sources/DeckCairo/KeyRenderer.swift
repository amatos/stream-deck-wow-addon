import CCairo
import DeckLink
import Foundation
import IconKit

/// Draws key images for the Stream Deck with Cairo. The Linux counterpart of DeckKit's
/// CoreGraphics renderer: same layout and colours, so keys look alike on both.
public enum KeyRenderer {
    /// Key image size in pixels (Stream Deck XL keys are 96 pt; 144 px covers high-DPI).
    public static let size = 144

    /// Renders a face. `icon` is the slot's icon image, if loaded.
    public static func render(_ face: KeyFace, icon: RGBAImage?) -> RGBAImage {
        let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, Int32(size), Int32(size))
        defer { cairo_surface_destroy(surface) }
        let cr = cairo_create(surface)
        defer { cairo_destroy(cr) }
        let s = Double(size)

        paint(cr, 0, 0, 0, 1)
        if face.hasAction, let icon {
            draw(face.dimmed ? greyscale(icon) : icon, cr)
            if face.dimmed { paint(cr, 0, 0, 0, 0.45) }
            if face.noMana { paint(cr, 0.15, 0.35, 1.0, 0.45) }
        } else if face.hasAction {
            // Icon not extracted yet: a neutral placeholder.
            cairo_set_source_rgba(cr, 0.18, 0.18, 0.2, 1)
            cairo_rectangle(cr, 8, 8, s - 16, s - 16)
            cairo_fill(cr)
        }

        if face.glow {
            cairo_set_source_rgba(cr, 1.0, 0.82, 0.2, 1)
            cairo_set_line_width(cr, 10)
            cairo_rectangle(cr, 5, 5, s - 10, s - 10)
            cairo_stroke(cr)
        }

        if face.hasCount, let count = face.count {
            drawCount(cr, String(count))
        }

        if !face.connected {
            // No live data: fade everything so stale state is obvious.
            paint(cr, 0, 0, 0, 0.7)
        }
        return image(of: surface)
    }

    /// PNG as a data URL, the form Stream Deck's setImage accepts.
    public static func dataURL(_ face: KeyFace, icon: RGBAImage?) throws -> String {
        "data:image/png;base64," + Data(try render(face, icon: icon).png()).base64EncodedString()
    }

    static func paint(_ cr: OpaquePointer?, _ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        cairo_set_source_rgba(cr, r, g, b, a)
        cairo_paint(cr)
    }

    /// Draws the icon scaled to fill the key.
    static func draw(_ icon: RGBAImage, _ cr: OpaquePointer?) {
        let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, Int32(icon.width), Int32(icon.height))
        defer { cairo_surface_destroy(surface) }
        let stride = Int(cairo_image_surface_get_stride(surface))
        let data = cairo_image_surface_get_data(surface)!
        for y in 0..<icon.height {
            let row = UnsafeMutableRawPointer(data + y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<icon.width {
                // ARGB32 is premultiplied, one native-endian 32-bit word per pixel.
                let i = (y * icon.width + x) * 4
                let a = UInt32(icon.pixels[i + 3])
                let r = UInt32(icon.pixels[i]) * a / 255
                let g = UInt32(icon.pixels[i + 1]) * a / 255
                let b = UInt32(icon.pixels[i + 2]) * a / 255
                row[x] = a << 24 | r << 16 | g << 8 | b
            }
        }
        cairo_surface_mark_dirty(surface)

        cairo_save(cr)
        cairo_scale(cr, Double(size) / Double(icon.width), Double(size) / Double(icon.height))
        cairo_set_source_surface(cr, surface, 0, 0)
        let pattern = cairo_get_source(cr)
        cairo_pattern_set_filter(pattern, CAIRO_FILTER_GOOD)
        // Repeat the edge pixels when scaling, so the icon's border doesn't fade into the background.
        cairo_pattern_set_extend(pattern, CAIRO_EXTEND_PAD)
        cairo_paint(cr)
        cairo_restore(cr)
    }

    /// The icon in grey, composited onto black. Like DeckKit's CoreGraphics conversion, it takes
    /// the luminance of the linear (not gamma-encoded) colour, so both platforms dim to the same grey.
    static func greyscale(_ icon: RGBAImage) -> RGBAImage {
        func linear(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var pixels = icon.pixels
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let y = 0.2126 * linear(pixels[i]) + 0.7152 * linear(pixels[i + 1]) + 0.0722 * linear(pixels[i + 2])
            let encoded = y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1 / 2.4) - 0.055
            let grey = UInt8((encoded * Double(pixels[i + 3])).rounded())
            pixels.replaceSubrange(i..<(i + 4), with: [grey, grey, grey, 255])
        }
        return RGBAImage(width: icon.width, height: icon.height, pixels: pixels)
    }

    /// The count in bold white with a black outline, bottom right.
    static func drawCount(_ cr: OpaquePointer?, _ text: String) {
        cairo_select_font_face(cr, "sans-serif", CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)
        cairo_set_font_size(cr, 40)
        var extents = cairo_text_extents_t()
        cairo_text_extents(cr, text, &extents)
        cairo_move_to(cr, Double(size) - 10 - extents.x_advance, Double(size) - 12)
        cairo_text_path(cr, text)
        // The outline matches DeckKit's CoreText stroke: 16% of the 40 pt font size.
        cairo_set_source_rgba(cr, 0, 0, 0, 1)
        cairo_set_line_width(cr, 6.4)
        cairo_stroke_preserve(cr)
        cairo_set_source_rgba(cr, 1, 1, 1, 1)
        cairo_fill(cr)
    }

    /// Reads the surface back as RGBA. Keys start from opaque black, so every pixel is opaque
    /// and premultiplied colour is already straight colour.
    static func image(of surface: OpaquePointer?) -> RGBAImage {
        cairo_surface_flush(surface)
        let stride = Int(cairo_image_surface_get_stride(surface))
        let data = cairo_image_surface_get_data(surface)!
        var pixels: [UInt8] = []
        pixels.reserveCapacity(size * size * 4)
        for y in 0..<size {
            let row = UnsafeRawPointer(data + y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<size {
                let word = row[x]
                pixels += [UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word), 255]
            }
        }
        return RGBAImage(width: size, height: size, pixels: pixels)
    }
}
