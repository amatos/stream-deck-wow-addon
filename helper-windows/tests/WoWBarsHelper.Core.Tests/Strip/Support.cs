using System.Text.Json;
using StbImageSharp;
using WoWBarsHelper.Core.Strip;

namespace WoWBarsHelper.Core.Tests.Strip;

/// <summary>Renders frames into images the way the addon draws them. Mirrors StripKitTests/Support.swift.</summary>
static class Render
{
    static readonly int[] Levels = [0, 85, 170, 255];

    /// <summary>3x5 test glyphs, one string per row; the decoder learns them from the reference line.</summary>
    static readonly string[][] Font =
    [
        ["###", "#.#", "#.#", "#.#", "###"], // 0
        [".#.", "##.", ".#.", ".#.", "###"], // 1
        ["###", "..#", "###", "#..", "###"], // 2
        ["###", "..#", ".##", "..#", "###"], // 3
        ["#.#", "#.#", "###", "..#", "..#"], // 4
        ["###", "#..", "###", "..#", "##."], // 5
        ["###", "#..", "###", "#.#", "###"], // 6
        ["###", "..#", ".#.", ".#.", ".#."], // 7
        ["###", "#.#", "###", "#.#", "###"], // 8
        ["###", "#.#", "###", "..#", "###"], // 9
    ];

    public sealed record Options
    {
        public int OriginX { get; init; }
        public int OriginY { get; init; }
        public int Scale { get; init; } = 1; // integer pixel scale
        public int Width { get; init; } = 320;
        public int Height { get; init; } = 160;
        public (int, int, int) Background { get; init; } = (12, 14, 20);
        public Func<int, int> Colour { get; init; } = v => v; // per-channel distortion
        public bool DrawReference { get; init; } = true;
    }

    public static RgbImage Image(StripFrame frame, int?[]? counts = null, Options? o = null) =>
        Image(frame.Symbols, counts, o);

    public static RgbImage Image(int[] symbols, int?[]? counts = null, Options? o = null)
    {
        o ??= new Options();
        counts ??= [];
        var img = new RgbImage(o.Width, o.Height, o.Background);
        int pitch = Spec.Block * o.Scale;
        // Grid background and blocks.
        img.Fill(o.OriginX, o.OriginY, Spec.GridPixelWidth * o.Scale, Spec.GridRows * pitch, (0, 0, 0));
        for (int i = 0; i < symbols.Length; i++)
        {
            var (r, g, b) = Spec.Levels(symbols[i]);
            img.Fill(
                o.OriginX + i % Spec.Width * pitch, o.OriginY + i / Spec.Width * pitch, pitch, pitch,
                (o.Colour(Levels[r]), o.Colour(Levels[g]), o.Colour(Levels[b])));
        }
        // Count area background: reference line plus count lines.
        int lines = 1 + (counts.Length + Spec.CountCellsPerLine - 1) / Spec.CountCellsPerLine;
        img.Fill(
            o.OriginX, o.OriginY + Spec.CountAreaY * o.Scale,
            Spec.CountAreaWidth * o.Scale, lines * Spec.CountLineHeight * o.Scale, (0, 0, 0));
        if (o.DrawReference) Text(img, "0123456789", 0, 0, o);
        for (int k = 0; k < counts.Length; k++)
        {
            if (counts[k] is not { } count) continue;
            Text(img, count.ToString(), k % Spec.CountCellsPerLine * Spec.CountCellWidth, 1 + k / Spec.CountCellsPerLine, o);
        }
        return img;
    }

    static void Text(RgbImage img, string s, int x, int line, Options o)
    {
        int cx = x;
        int top = Spec.CountAreaY + line * Spec.CountLineHeight + 2;
        foreach (char ch in s)
        {
            if (char.IsAsciiDigit(ch)) Glyph(img, Font[ch - '0'], cx, top, o);
            cx += 4;
        }
    }

    static void Glyph(RgbImage img, string[] rows, int x, int y, Options o)
    {
        for (int ry = 0; ry < rows.Length; ry++)
            for (int rx = 0; rx < rows[ry].Length; rx++)
                if (rows[ry][rx] == '#')
                    img.Fill(o.OriginX + (x + rx) * o.Scale, o.OriginY + (y + ry) * o.Scale, o.Scale, o.Scale, (255, 255, 255));
    }
}

static class Fixtures
{
    public static string Path(string name) => System.IO.Path.Combine(AppContext.BaseDirectory, "Fixtures", name);

    public static RgbImage Png(string name)
    {
        using var stream = File.OpenRead(Path(name));
        var decoded = ImageResult.FromStream(stream, ColorComponents.RedGreenBlueAlpha);
        var img = new RgbImage(decoded.Width, decoded.Height);
        for (int y = 0; y < decoded.Height; y++)
            for (int x = 0; x < decoded.Width; x++)
            {
                int i = (y * decoded.Width + x) * 4;
                img.Set(x, y, (decoded.Data[i], decoded.Data[i + 1], decoded.Data[i + 2]));
            }
        return img;
    }

    public sealed record LuaSlot(
        int Icon, bool HasAction, bool Usable, bool NoMana, bool Glow, bool RangeApplies, bool InRange, bool HasCount);

    public sealed record LuaFrame(int Sequence, int Flags, LuaSlot[] Slots, int[] Symbols);

    public static LuaFrame Lua() =>
        JsonSerializer.Deserialize<LuaFrame>(
            File.ReadAllText(Path("lua-frame.json")), new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
}

static class Samples
{
    public static StripFrame Frame(int sequence = 7, params int[] counted)
    {
        var slots = new SlotState[Spec.Slots];
        slots[0] = new SlotState(IconID: 136048, HasAction: true, Usable: true);
        slots[4] = new SlotState(IconID: 135820, HasAction: true, NoMana: true, Glow: true);
        slots[30] = new SlotState(IconID: 1, HasAction: true, RangeApplies: true, InRange: false);
        foreach (int i in counted)
        {
            slots[i].HasAction = true;
            slots[i].IconID = 1000 + i;
            slots[i].HasCount = true;
        }
        return new StripFrame(sequence, new GlobalFlags(BindingsApplied: true), slots);
    }
}
