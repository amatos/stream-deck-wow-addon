namespace WoWBarsHelper.Core.Strip;

/// <summary>Constants from docs/strip-format.md (version 5). Mirrors helper/Sources/StripKit/Spec.swift.</summary>
public static class Spec
{
    public const int Version = 5;
    public const int Block = 1;
    public const int Width = 48;
    public const int Slots = 60;
    public const int SymbolsPerSlot = 6;
    public const int SymbolCount = 374;

    /// <summary>Marker symbols 0-3: magenta, green, cyan, yellow.</summary>
    public static readonly int[] Marker = [51, 12, 15, 60];

    /// <summary>Calibration symbols 4-7: greys at levels 0...3.</summary>
    public static readonly int[] Calibration = [0, 21, 42, 63];

    public const int HeaderSymbols = 12; // marker, calibration, version, sequence, flags
    public const int ChecksumFirst = 8; // version
    public const int ChecksumLast = 371; // last slot record symbol

    /// <summary>Buttons mirrored per bar (1-5).</summary>
    public static readonly int[] BarButtons = [12, 12, 12, 12, 12];

    /// <summary>Bar (1-5) and button (1-12) for a 0-based strip slot, or null when out of range.</summary>
    public static (int Bar, int Button)? BarButton(int slot) =>
        slot is >= 0 and < Slots ? (slot / 12 + 1, slot % 12 + 1) : null;

    // Count area (§7), in strip pixels: 2 px below the grid, 50 px wide, 7 px digits.
    public const int CountGap = 2;
    public const int CountAreaWidth = 50;
    public static int CountAreaY => GridRows * Block + CountGap;
    public const int CountLineHeight = 7;
    public const int CountCellWidth = 25;
    public const int CountCellsPerLine = 2;
    public const int GridPixelWidth = Width * Block;

    public static int GridRows => (SymbolCount + Width - 1) / Width;

    /// <summary>Fletcher-style checksum over symbols[from...to].</summary>
    public static (int A, int B) Checksum(IReadOnlyList<int> symbols, int from, int to)
    {
        int a = 0, b = 0;
        for (int i = from; i <= to; i++)
        {
            a = (a + symbols[i]) % 64;
            b = (b + a) % 64;
        }
        return (a, b);
    }

    public static (int R, int G, int B) Levels(int symbol) => ((symbol >> 4) & 3, (symbol >> 2) & 3, symbol & 3);
}
