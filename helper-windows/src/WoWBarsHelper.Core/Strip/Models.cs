namespace WoWBarsHelper.Core.Strip;

// Mirrors helper/Sources/StripKit/Models.swift.

public readonly record struct GlobalFlags(
    bool InCombat = false, bool BindingsApplied = false, bool BindingsPending = false, bool CountsSecret = false)
{
    public static GlobalFlags FromSymbol(int symbol) =>
        new((symbol & 1) != 0, (symbol & 2) != 0, (symbol & 4) != 0, (symbol & 8) != 0);

    public int Symbol =>
        (InCombat ? 1 : 0) | (BindingsApplied ? 2 : 0) | (BindingsPending ? 4 : 0) | (CountsSecret ? 8 : 0);
}

public record struct SlotState(
    int IconID = 0,
    bool HasAction = false,
    bool Usable = false,
    bool NoMana = false,
    bool Glow = false,
    bool RangeApplies = false,
    bool InRange = false,
    bool HasCount = false,
    int? Count = null)
{
    /// <summary>Decodes a 6-symbol slot record (§5.2).</summary>
    public static SlotState FromRecord(ReadOnlySpan<int> record)
    {
        ulong value = 0;
        foreach (int s in record) value = value << 6 | (uint)s;
        int flags = (int)(value & 0xFFF);
        bool Bit(int n) => (flags >> n & 1) == 1;
        return new SlotState(
            IconID: (int)(value >> 12),
            HasAction: Bit(11), Usable: Bit(10), NoMana: Bit(9), Glow: Bit(8),
            RangeApplies: Bit(7), InRange: Bit(7) && Bit(6), HasCount: Bit(5));
    }

    /// <summary>Encodes into a 6-symbol slot record (used by tests and tooling).</summary>
    public readonly int[] Record
    {
        get
        {
            int flags = 0;
            if (HasAction) flags |= 1 << 11;
            if (Usable) flags |= 1 << 10;
            if (NoMana) flags |= 1 << 9;
            if (Glow) flags |= 1 << 8;
            if (RangeApplies) flags |= 1 << 7;
            if (RangeApplies && InRange) flags |= 1 << 6;
            if (HasCount) flags |= 1 << 5;
            ulong value = (ulong)(uint)(IconID & 0xFFFFFF) << 12 | (uint)flags;
            var record = new int[Spec.SymbolsPerSlot];
            for (int i = 0; i < Spec.SymbolsPerSlot; i++)
                record[i] = (int)(value >> (6 * (Spec.SymbolsPerSlot - 1 - i)) & 63);
            return record;
        }
    }
}

public sealed record StripFrame(int Sequence, GlobalFlags Flags, SlotState[] Slots, int Version = Spec.Version)
{
    /// <summary>Builds the full symbol sequence (§4), including marker and checksum.</summary>
    public int[] Symbols
    {
        get
        {
            var symbols = new List<int>(Spec.SymbolCount);
            symbols.AddRange(Spec.Marker);
            symbols.AddRange(Spec.Calibration);
            symbols.Add(Version);
            symbols.Add((Sequence % 4096) >> 6);
            symbols.Add(Sequence % 64);
            symbols.Add(Flags.Symbol);
            for (int i = 0; i < Spec.Slots; i++)
                symbols.AddRange((i < Slots.Length ? Slots[i] : new SlotState()).Record);
            var (a, b) = Spec.Checksum(symbols, Spec.ChecksumFirst, Spec.ChecksumLast);
            symbols.Add(a);
            symbols.Add(b);
            return [.. symbols];
        }
    }

    public bool Equals(StripFrame? other) =>
        other is not null && Version == other.Version && Sequence == other.Sequence && Flags == other.Flags
        && Slots.AsSpan().SequenceEqual(other.Slots);

    public override int GetHashCode() => HashCode.Combine(Version, Sequence, Flags, Slots.Length);

    /// <summary>A copy whose slot array can be changed without touching this frame.</summary>
    public StripFrame Copy() => this with { Slots = (SlotState[])Slots.Clone() };
}

/// <summary>Where the strip sits in a captured image.</summary>
/// <param name="OriginX">Left pixel of the marker's first block.</param>
/// <param name="OriginY">Top pixel of the marker's first block.</param>
/// <param name="Pitch">Block pitch in captured pixels.</param>
public readonly record struct StripGeometry(int OriginX, int OriginY, double Pitch)
{
    /// <summary>Captured pixels per strip pixel.</summary>
    public double Scale => Pitch / Spec.Block;
}
