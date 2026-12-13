using WoWBarsHelper.Core.Strip;

namespace WoWBarsHelper.Core.Tests.Strip;

public class TrackerTests
{
    static RgbImage Image(StripFrame frame, int x = 0, int?[]? counts = null) =>
        Render.Image(frame, counts, new Render.Options { OriginX = x, Width = 400 });

    static RgbImage Blank() => new(400, 160);

    [Fact]
    public void StartsSearching() => Assert.Equal(TrackerStatus.Searching, new StripTracker().Status(0));

    [Fact]
    public void FindsAndFollowsTheStrip()
    {
        var t = new StripTracker();
        Assert.True(t.Process(Image(Samples.Frame(1)), 0));
        Assert.Equal(TrackerStatus.Connected, t.Status(0.1));
        Assert.Equal(1, t.Frame?.Sequence);
        // Same sequence again is not new.
        Assert.False(t.Process(Image(Samples.Frame(1)), 0.1));
        Assert.True(t.Process(Image(Samples.Frame(2)), 0.2));
    }

    [Fact]
    public void GoesStaleWithoutGoodFrames()
    {
        var t = new StripTracker();
        t.Process(Image(Samples.Frame()), 0);
        Assert.Equal(TrackerStatus.Connected, t.Status(2.4));
        Assert.Equal(TrackerStatus.Stale, t.Status(2.6));
    }

    [Fact]
    public void ToleratesATornFrame()
    {
        var t = new StripTracker();
        t.Process(Image(Samples.Frame(1)), 0);
        var torn = Samples.Frame(2).Symbols;
        torn[100] ^= 3;
        Assert.False(t.Process(Render.Image(torn, o: new Render.Options { Width = 400 }), 0.05));
        Assert.Equal(DecodeFailure.BadChecksum, t.LastFailure);
        Assert.Equal(1, t.BadFrames);
        Assert.NotNull(t.Geometry);
        Assert.Equal(1, t.Frame?.Sequence);
        Assert.True(t.Process(Image(Samples.Frame(3)), 0.1));
        Assert.Equal(0, t.BadFrames);
    }

    [Fact]
    public void SearchesAgainWhenTheStripMoves()
    {
        var t = new StripTracker();
        t.Process(Image(Samples.Frame(1)), 0);
        Assert.True(t.Process(Image(Samples.Frame(2), x: 100), 1));
        Assert.Equal(100, t.Geometry?.OriginX);
    }

    [Fact]
    public void ThrottlesSearches()
    {
        var t = new StripTracker();
        t.Process(Blank(), 0);
        Assert.Equal(0, t.LastSearchTime);
        t.Process(Blank(), 0.2);
        Assert.Equal(0, t.LastSearchTime);
        // Even a good image waits for the search interval.
        Assert.False(t.Process(Image(Samples.Frame()), 0.3));
        Assert.True(t.Process(Image(Samples.Frame()), 0.6));
    }

    [Fact]
    public void ForgetsTheGeometryWhenTheStripDisappears()
    {
        var t = new StripTracker();
        t.Process(Image(Samples.Frame()), 0);
        t.Process(Blank(), 1);
        Assert.Null(t.Geometry);
        Assert.NotNull(t.Frame);
        Assert.Equal(DecodeFailure.NoMarker, t.LastFailure);
    }

    [Fact]
    public void RecordsWhyTheFirstSearchFailed()
    {
        var t = new StripTracker();
        t.Process(Blank(), 0);
        Assert.Equal(TrackerStatus.Searching, t.Status(0));
        Assert.Equal(DecodeFailure.NoMarker, t.LastFailure);
        t.Process(Image(Samples.Frame()), 1);
        Assert.Null(t.LastFailure);
    }

    [Fact]
    public void KeepsTheLastCountWhenUnreadable()
    {
        var t = new StripTracker();
        var frame = Samples.Frame(7, 3);
        t.Process(Image(frame, counts: [5]), 0);
        Assert.Equal(5, t.Frame?.Slots[3].Count);
        t.Process(Image(frame with { Sequence = frame.Sequence + 1 }, counts: [null]), 0.1);
        Assert.Equal(5, t.Frame?.Slots[3].Count);
    }

    [Fact]
    public void DropsTheOldCountWhenTheIconChanges()
    {
        var t = new StripTracker();
        var frame = Samples.Frame(7, 3);
        t.Process(Image(frame, counts: [5]), 0);
        var next = frame.Copy() with { Sequence = frame.Sequence + 1 };
        next.Slots[3].IconID = 4242;
        t.Process(Image(next, counts: [null]), 0.1);
        Assert.Null(t.Frame?.Slots[3].Count);
    }
}
