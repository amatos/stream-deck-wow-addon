using WoWBarsHelper.Core.Strip;

namespace WoWBarsHelper.Core.Tests.Strip;

public class ModelTests
{
    [Fact]
    public void SlotRecordRoundTrips()
    {
        var slot = new SlotState(
            IconID: 136048, HasAction: true, Usable: true, NoMana: true, Glow: true,
            RangeApplies: true, InRange: true, HasCount: true);
        Assert.Equal(slot, SlotState.FromRecord(slot.Record));
    }

    [Fact]
    public void EmptySlotIsZeros() => Assert.Equal([0, 0, 0, 0, 0, 0], new SlotState().Record);

    [Fact]
    public void InRangeNeedsRangeApplies() =>
        Assert.False(SlotState.FromRecord(new SlotState(InRange: true).Record).InRange);

    [Fact]
    public void LargestIconFits() =>
        Assert.Equal(0xFFFFFF, SlotState.FromRecord(new SlotState(IconID: 0xFFFFFF).Record).IconID);

    [Fact]
    public void GlobalFlagsRoundTrip()
    {
        for (int symbol = 0; symbol < 16; symbol++) Assert.Equal(symbol, GlobalFlags.FromSymbol(symbol).Symbol);
        Assert.Equal(new GlobalFlags(InCombat: true, CountsSecret: true), GlobalFlags.FromSymbol(9));
    }

    [Fact]
    public void FrameSymbolsFollowTheSpec()
    {
        var s = new StripFrame(4097, new GlobalFlags(InCombat: true), []).Symbols;
        Assert.Equal(Spec.SymbolCount, s.Length);
        Assert.Equal(Spec.Marker, s[0..4]);
        Assert.Equal(Spec.Calibration, s[4..8]);
        Assert.Equal(5, s[8]);
        Assert.Equal((0, 1), (s[9], s[10])); // 4097 wraps to 1
        Assert.Equal(1, s[11]);
        var (a, b) = Spec.Checksum(s, 8, 371);
        Assert.Equal((a, b), (s[372], s[373]));
    }

    [Fact]
    public void ChecksumMatchesHandComputedValue()
    {
        Assert.Equal((6, 10), Spec.Checksum([1, 2, 3], 0, 2));
        Assert.Equal((62, 61), Spec.Checksum([63, 63], 0, 1));
    }

    [Fact]
    public void MarkerAndCalibrationLevels()
    {
        Assert.Equal((3, 0, 3), Spec.Levels(51));
        Assert.Equal((3, 3, 0), Spec.Levels(60));
        Assert.Equal((1, 1, 1), Spec.Levels(21));
        Assert.Equal(8, Spec.GridRows);
        Assert.Equal(10, Spec.CountAreaY);
        Assert.Equal((1, 1), Spec.BarButton(0));
        Assert.Equal((3, 12), Spec.BarButton(35));
        Assert.Equal((4, 1), Spec.BarButton(36));
        Assert.Equal((4, 8), Spec.BarButton(43));
        Assert.Equal((4, 12), Spec.BarButton(47));
        Assert.Equal((5, 12), Spec.BarButton(59));
        Assert.Null(Spec.BarButton(60));
        Assert.Null(Spec.BarButton(-1));
    }

    [Fact]
    public void GeometryScale()
    {
        Assert.Equal(2, new StripGeometry(0, 0, 2).Scale);
        Assert.Equal(1, new StripGeometry(0, 0, 1).Scale);
    }

    /// <summary>The addon (Lua) and helper (C#) must agree on every symbol.</summary>
    [Fact]
    public void EncodingMatchesLuaAddon()
    {
        var lua = Fixtures.Lua();
        SlotState[] slots =
        [
            .. lua.Slots.Select(s => new SlotState(
                s.Icon, s.HasAction, s.Usable, s.NoMana, s.Glow, s.RangeApplies, s.InRange, s.HasCount)),
        ];
        var frame = new StripFrame(lua.Sequence, GlobalFlags.FromSymbol(lua.Flags), slots);
        Assert.Equal(lua.Symbols, frame.Symbols);
    }

    [Fact]
    public void BgraPixelsReadsChannelsInOrder()
    {
        byte[] bytes = [10, 20, 30, 255, 1, 2, 3, 255]; // B, G, R, A
        var px = new BgraPixels(bytes, 2, 1, 8);
        Assert.Equal(new Rgb(30, 20, 10), px.Rgb(0, 0));
        Assert.Equal(new Rgb(3, 2, 1), px.Rgb(1, 0));
    }

    [Fact]
    public void RgbImageIgnoresOutOfBoundsWrites()
    {
        var img = new RgbImage(2, 2);
        img.Set(-1, 0, (255, 255, 255));
        img.Set(2, 2, (255, 255, 255));
        img.Set(1, 1, (300, -5, 7));
        Assert.Equal(new Rgb(255, 0, 7), img.Rgb(1, 1));
        Assert.Equal(new Rgb(0, 0, 0), img.Rgb(0, 0));
    }

    [Fact]
    public void FramesCompareBySlotContents()
    {
        var a = Samples.Frame();
        var b = Samples.Frame();
        Assert.Equal(a, b);
        b.Slots[3].Glow = true;
        Assert.NotEqual(a, b);
        Assert.False(a.Equals(null));
    }
}
