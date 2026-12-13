namespace WoWBarsHelper.Core.Strip;

// Mirrors helper/Sources/StripKit/StripDecoder.swift.

public enum FailureKind { NoMarker, OffImage, BadMarker, BadVersion, BadChecksum }

/// <summary>Why a strip did not decode. <c>Version</c> is set only for <see cref="FailureKind.BadVersion"/>.</summary>
public readonly record struct DecodeFailure(FailureKind Kind, int Version = 0)
{
    public static readonly DecodeFailure NoMarker = new(FailureKind.NoMarker);
    public static readonly DecodeFailure OffImage = new(FailureKind.OffImage);
    public static readonly DecodeFailure BadMarker = new(FailureKind.BadMarker);
    public static readonly DecodeFailure BadChecksum = new(FailureKind.BadChecksum);
    public static DecodeFailure BadVersion(int version) => new(FailureKind.BadVersion, version);
}

/// <summary>A decoded frame, or the reason decoding failed.</summary>
public readonly record struct DecodeResult(StripFrame? Frame, DecodeFailure? Failure)
{
    public static DecodeResult Ok(StripFrame frame) => new(frame, null);
    public static DecodeResult Fail(DecodeFailure failure) => new(null, failure);
}

/// <summary>Finds and decodes the strip in a captured image (docs/strip-format.md §2-§7).</summary>
public static class StripDecoder
{
    // Locating

    static bool IsMagenta(Rgb p) => p.R > 140 && p.G < 110 && p.B > 140;
    static bool IsGreen(Rgb p) => p.G > 140 && p.R < 110 && p.B < 110;
    static bool IsCyan(Rgb p) => p.G > 140 && p.B > 140 && p.R < 110;
    static bool IsYellow(Rgb p) => p.R > 140 && p.G > 140 && p.B < 110;

    static readonly Func<Rgb, bool>[] MarkerTests = [IsMagenta, IsGreen, IsCyan, IsYellow];

    /// <summary>Candidate geometries: top-left corners of magenta-green-cyan-yellow runs.</summary>
    public static List<StripGeometry> Candidates<P>(P img, int limit = 16) where P : IPixelSource
    {
        var found = new List<StripGeometry>();
        for (int y = 0; y < img.Height; y++)
        {
            int x = 0;
            while (x < img.Width)
            {
                if (!IsMagenta(img.Rgb(x, y)))
                {
                    x++;
                    continue;
                }
                // Only consider the top-left corner of a magenta area.
                if (y > 0 && IsMagenta(img.Rgb(x, y - 1)))
                {
                    x++;
                    continue;
                }
                if (MarkerGeometry(img, x, y) is { } g)
                {
                    found.Add(g);
                    if (found.Count >= limit) return found;
                }
                // Skip the rest of this magenta run.
                while (x < img.Width && IsMagenta(img.Rgb(x, y))) x++;
            }
        }
        return found;
    }

    static StripGeometry? MarkerGeometry<P>(P img, int x, int y) where P : IPixelSource
    {
        int run = 0;
        while (x + run < img.Width && IsMagenta(img.Rgb(x + run, y))) run++;
        if (run < 1) return null;
        // Measure along a row inside the block, away from blended edges.
        int row = y + run / 2;
        if (row >= img.Height) return null;
        var starts = new int[4];
        int cx = x;
        for (int t = 0; t < 4; t++)
        {
            var test = MarkerTests[t];
            while (cx < img.Width && !test(img.Rgb(cx, row)))
            {
                cx++;
                if (cx - x > run * 6) return null;
            }
            if (cx >= img.Width) return null;
            starts[t] = cx;
            while (cx < img.Width && test(img.Rgb(cx, row))) cx++;
        }
        double pitch = (starts[3] - starts[0]) / 3.0;
        if (pitch < 1) return null;
        for (int i = 1; i < 4; i++)
        {
            double gap = starts[i] - starts[i - 1];
            if (Math.Abs(gap - pitch) > 1.5) return null;
        }
        // Keep the run measured on the first row only if it agrees with the pitch.
        if (Math.Abs(run - pitch) > 1.5 && run > pitch) return null;
        return new StripGeometry(x, y, pitch);
    }

    // Sampling

    /// <summary>
    /// Block <paramref name="index"/>'s colour, or null when off-image: its single pixel for blocks
    /// under 2 px, otherwise the average of its central 2x2 pixels.
    /// </summary>
    internal static Rgb? Sample<P>(P img, StripGeometry g, int index) where P : IPixelSource
    {
        int col = index % Spec.Width;
        int row = index / Spec.Width;
        if (g.Pitch < 2)
        {
            int x = g.OriginX + (int)Math.Floor(col * g.Pitch);
            int y = g.OriginY + (int)Math.Floor(row * g.Pitch);
            if (x < 0 || y < 0 || x >= img.Width || y >= img.Height) return null;
            return img.Rgb(x, y);
        }
        double cx = g.OriginX + (col + 0.5) * g.Pitch;
        double cy = g.OriginY + (row + 0.5) * g.Pitch;
        int x0 = (int)Math.Floor(cx - 0.5);
        int y0 = (int)Math.Floor(cy - 0.5);
        if (x0 < 0 || y0 < 0 || x0 + 1 >= img.Width || y0 + 1 >= img.Height) return null;
        int r = 0, gg = 0, b = 0;
        for (int dy = 0; dy < 2; dy++)
            for (int dx = 0; dx < 2; dx++)
            {
                var p = img.Rgb(x0 + dx, y0 + dy);
                r += p.R;
                gg += p.G;
                b += p.B;
            }
        return new Rgb(r / 4, gg / 4, b / 4);
    }

    /// <summary>Measured values of levels 0...3 per channel, from the calibration blocks.</summary>
    public sealed class Calibration
    {
        readonly int[][] levels; // [channel][level]

        Calibration(int[][] levels) => this.levels = levels;

        /// <summary>Null unless there are 4 samples, each level at least 20 above the one below it.</summary>
        public static Calibration? From(IReadOnlyList<Rgb> samples)
        {
            if (samples.Count != 4) return null;
            int[][] levels = [[.. samples.Select(s => s.R)], [.. samples.Select(s => s.G)], [.. samples.Select(s => s.B)]];
            foreach (var ch in levels)
                for (int k = 1; k < 4; k++)
                    if (ch[k] - ch[k - 1] < 20) return null;
            return new Calibration(levels);
        }

        public int Classify(int value, int channel)
        {
            int best = 0, bestDistance = int.MaxValue;
            for (int k = 0; k < 4; k++)
            {
                int d = Math.Abs(value - levels[channel][k]);
                if (d < bestDistance)
                {
                    best = k;
                    bestDistance = d;
                }
            }
            return best;
        }

        public int Symbol(Rgb p) => Classify(p.R, 0) << 4 | Classify(p.G, 1) << 2 | Classify(p.B, 2);
    }

    /// <summary>Reads all symbols, or null when the grid is off-image or calibration is unusable.</summary>
    public static int[]? Symbols<P>(P img, StripGeometry g) where P : IPixelSource
    {
        var cal = new List<Rgb>(4);
        for (int i = 4; i < 8; i++)
        {
            if (Sample(img, g, i) is not { } s) return null;
            cal.Add(s);
        }
        if (Calibration.From(cal) is not { } calibration) return null;
        var symbols = new int[Spec.SymbolCount];
        for (int i = 0; i < Spec.SymbolCount; i++)
        {
            if (Sample(img, g, i) is not { } s) return null;
            symbols[i] = calibration.Symbol(s);
        }
        return symbols;
    }

    // Decoding

    /// <summary>Decodes the data grid only (counts are left null).</summary>
    public static DecodeResult DecodeGrid<P>(P img, StripGeometry g) where P : IPixelSource
    {
        if (Symbols(img, g) is not { } s) return DecodeResult.Fail(DecodeFailure.OffImage);
        if (!s.AsSpan(0, 4).SequenceEqual(Spec.Marker)) return DecodeResult.Fail(DecodeFailure.BadMarker);
        if (s[8] != Spec.Version) return DecodeResult.Fail(DecodeFailure.BadVersion(s[8]));
        var (a, b) = Spec.Checksum(s, Spec.ChecksumFirst, Spec.ChecksumLast);
        if (s[Spec.ChecksumLast + 1] != a || s[Spec.ChecksumLast + 2] != b)
            return DecodeResult.Fail(DecodeFailure.BadChecksum);
        var slots = new SlotState[Spec.Slots];
        for (int i = 0; i < Spec.Slots; i++)
            slots[i] = SlotState.FromRecord(s.AsSpan(Spec.HeaderSymbols + i * Spec.SymbolsPerSlot, Spec.SymbolsPerSlot));
        return DecodeResult.Ok(new StripFrame(s[9] * 64 + s[10], GlobalFlags.FromSymbol(s[11]), slots, s[8]));
    }

    /// <summary>Decodes the grid and fills in counts read from the count area.</summary>
    public static DecodeResult Decode<P>(P img, StripGeometry g) where P : IPixelSource
    {
        var result = DecodeGrid(img, g);
        if (result.Frame is not { } frame) return result;
        int[] counted = [.. Enumerable.Range(0, frame.Slots.Length).Where(i => frame.Slots[i].HasCount)];
        if (counted.Length > 0 && CountReader.Create(img, g) is { } reader)
            for (int k = 0; k < counted.Length; k++)
                frame.Slots[counted[k]].Count = reader.ReadCell(img, k);
        return result;
    }

    /// <summary>
    /// Searches the whole image and returns the first candidate that decodes. When none decodes,
    /// fails with NoMarker if there was no candidate, otherwise with the first one's failure.
    /// </summary>
    public static (StripGeometry Geometry, DecodeResult Result) Search<P>(P img) where P : IPixelSource
    {
        var firstFailure = DecodeFailure.NoMarker;
        var candidates = Candidates(img);
        for (int i = 0; i < candidates.Count; i++)
        {
            var result = Decode(img, candidates[i]);
            if (result.Frame is not null) return (candidates[i], result);
            if (i == 0) firstFailure = result.Failure!.Value;
        }
        return (default, DecodeResult.Fail(firstFailure));
    }

    /// <summary>Searches the whole image and returns the first candidate that decodes.</summary>
    public static (StripGeometry Geometry, StripFrame Frame)? Locate<P>(P img) where P : IPixelSource
    {
        var (g, result) = Search(img);
        return result.Frame is { } frame ? (g, frame) : null;
    }
}
