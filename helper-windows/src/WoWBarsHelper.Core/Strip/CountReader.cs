namespace WoWBarsHelper.Core.Strip;

/// <summary>
/// Reads count digits from the count area (§7) using glyph templates learned from the reference
/// line "0123456789". Mirrors helper/Sources/StripKit/CountReader.swift.
/// </summary>
public sealed class CountReader
{
    /// <summary>A glyph as columns of ink bits, top to bottom across the line height.</summary>
    public sealed record Glyph(bool[][] Columns)
    {
        public int Width => Columns.Length;
    }

    public IReadOnlyList<Glyph> Templates { get; } // index = digit
    readonly StripGeometry geometry;

    CountReader(IReadOnlyList<Glyph> templates, StripGeometry g)
    {
        Templates = templates;
        geometry = g;
    }

    /// <summary>Learns templates from the reference line. Null when it does not hold exactly 10 glyphs.</summary>
    public static CountReader? Create<P>(P img, StripGeometry g) where P : IPixelSource
    {
        var glyphs = Glyphs(img, LineRect(g, 0, 0, Spec.CountAreaWidth));
        return glyphs.Count == 10 ? new CountReader(glyphs, g) : null;
    }

    internal readonly record struct Rect(int X, int Y, int W, int H);

    /// <summary>Rect of a count line, offsets in strip pixels (scaled to captured pixels).</summary>
    internal static Rect LineRect(StripGeometry g, int line, int x, int width)
    {
        double s = g.Scale;
        int Px(int v) => (int)Math.Round(v * s, MidpointRounding.AwayFromZero);
        return new Rect(
            g.OriginX + Px(x),
            g.OriginY + Px(Spec.CountAreaY + line * Spec.CountLineHeight),
            Px(width),
            Px(Spec.CountLineHeight));
    }

    static bool Ink(Rgb p) => (p.R * 299 + p.G * 587 + p.B * 114) / 1000 > 128;

    /// <summary>Splits a rect into glyphs on empty columns.</summary>
    internal static List<Glyph> Glyphs<P>(P img, Rect r) where P : IPixelSource
    {
        var glyphs = new List<Glyph>();
        var current = new List<bool[]>();
        int x1 = Math.Min(r.X + r.W, img.Width);
        int y1 = Math.Min(r.Y + r.H, img.Height);
        if (r.X < 0 || r.Y < 0 || x1 <= r.X || y1 <= r.Y) return glyphs;
        for (int x = r.X; x < x1; x++)
        {
            var column = new bool[y1 - r.Y];
            for (int y = r.Y; y < y1; y++) column[y - r.Y] = Ink(img.Rgb(x, y));
            if (column.Contains(true))
            {
                current.Add(column);
            }
            else if (current.Count > 0)
            {
                glyphs.Add(new Glyph([.. current]));
                current.Clear();
            }
        }
        if (current.Count > 0) glyphs.Add(new Glyph([.. current]));
        return glyphs;
    }

    /// <summary>Pixels a glyph may differ from its template (§7): 2, or 5% of the glyph area if larger.</summary>
    internal static int Tolerance(int area) => Math.Max(2, area / 20);

    /// <summary>Best matching digit, allowing a few differing pixels; null when nothing is close.</summary>
    public int? Match(Glyph glyph)
    {
        int? best = null;
        int bestMiss = int.MaxValue;
        for (int digit = 0; digit < Templates.Count; digit++)
        {
            var t = Templates[digit];
            if (t.Width != glyph.Width) continue;
            int miss = 0;
            foreach (var (a, b) in t.Columns.Zip(glyph.Columns))
                foreach (var (p, q) in a.Zip(b))
                    if (p != q) miss++;
            if (miss < bestMiss)
            {
                best = digit;
                bestMiss = miss;
            }
        }
        int area = glyph.Width * (glyph.Columns.FirstOrDefault()?.Length ?? 0);
        return best is { } d && bestMiss <= Tolerance(area) ? d : null;
    }

    /// <summary>Reads count cell <paramref name="k"/> (0-based). Null when empty or unreadable.</summary>
    public int? ReadCell<P>(P img, int k) where P : IPixelSource
    {
        int line = 1 + k / Spec.CountCellsPerLine;
        int col = k % Spec.CountCellsPerLine;
        var glyphs = Glyphs(img, LineRect(geometry, line, col * Spec.CountCellWidth, Spec.CountCellWidth));
        if (glyphs.Count == 0 || glyphs.Count > 7) return null;
        int value = 0;
        foreach (var glyph in glyphs)
        {
            if (Match(glyph) is not { } d) return null;
            value = value * 10 + d;
        }
        return value;
    }
}
