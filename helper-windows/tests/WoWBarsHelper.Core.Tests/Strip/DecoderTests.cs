using WoWBarsHelper.Core.Strip;

namespace WoWBarsHelper.Core.Tests.Strip;

public class DecoderTests
{
    static StripFrame? Decode(RgbImage img) => StripDecoder.Locate(img)?.Frame;

    static readonly StripGeometry Origin = new(0, 0, 1);

    [Fact]
    public void DecodesAtTheOrigin()
    {
        var frame = Samples.Frame();
        Assert.Equal(frame, Decode(Render.Image(frame)));
    }

    [Fact]
    public void FindsAStripAwayFromTheOrigin()
    {
        var o = new Render.Options { OriginX = 37, OriginY = 53, Width = 400, Height = 200 };
        var frame = Samples.Frame(4000);
        var (g, decoded) = StripDecoder.Locate(Render.Image(frame, o: o))!.Value;
        Assert.Equal(new StripGeometry(37, 53, 1), g);
        Assert.Equal(frame, decoded);
    }

    [Fact]
    public void HandlesDoubleScale()
    {
        var o = new Render.Options { Scale = 2, Width = 500, Height = 200 };
        var (g, decoded) = StripDecoder.Locate(Render.Image(Samples.Frame(7, 1, 2), [12, 7], o))!.Value;
        Assert.Equal(2, g.Pitch);
        Assert.Equal(12, decoded.Slots[1].Count);
        Assert.Equal(7, decoded.Slots[2].Count);
    }

    [Fact]
    public void HandlesTheVersion1BlockSize()
    {
        var o = new Render.Options { Scale = 4, Width = 800, Height = 400 };
        var (g, decoded) = StripDecoder.Locate(Render.Image(Samples.Frame(7, 7), [42], o))!.Value;
        Assert.Equal(4, g.Pitch);
        Assert.Equal(42, decoded.Slots[7].Count);
    }

    [Fact]
    public void ReadsSinglePixelBlocksExactly()
    {
        // Neighbouring 1 px blocks must not bleed into each other when sampled.
        var symbols = Samples.Frame().Symbols;
        var (g, _) = StripDecoder.Locate(Render.Image(symbols))!.Value;
        Assert.Equal(1, g.Pitch);
        symbols[13] = 63;
        symbols[14] = 0;
        Assert.Equal([63, 0], StripDecoder.Symbols(Render.Image(symbols), g)![13..15]);
    }

    [Fact]
    public void ToleratesColourShifts()
    {
        // Compress and lift levels, as a colour profile or gamma change might.
        var o = new Render.Options { Colour = v => 30 + v * 180 / 255 + (v == 85 ? 25 : 0) };
        var frame = Samples.Frame();
        Assert.Equal(frame, Decode(Render.Image(frame, o: o)));
    }

    [Fact]
    public void IgnoresDecoyMagentaAreas()
    {
        var o = new Render.Options { OriginX = 40, OriginY = 60, Width = 400, Height = 200 };
        var img = Render.Image(Samples.Frame(), o: o);
        img.Fill(2, 2, 20, 8, (255, 0, 255)); // magenta but no marker after it
        img.Fill(0, 20, 4, 4, (255, 0, 255)); // marker colours, wrong spacing
        img.Fill(4, 20, 9, 4, (0, 255, 0));
        Assert.Equal(Samples.Frame(), Decode(img));
    }

    [Fact]
    public void RejectsABadChecksum()
    {
        var symbols = Samples.Frame().Symbols;
        symbols[20] ^= 1;
        var img = Render.Image(symbols);
        Assert.Equal(DecodeFailure.BadChecksum, StripDecoder.DecodeGrid(img, Origin).Failure);
        Assert.Null(Decode(img));
    }

    [Fact]
    public void RejectsAnUnknownVersion()
    {
        var symbols = Samples.Frame().Symbols;
        symbols[8] = 6;
        Assert.Equal(DecodeFailure.BadVersion(6), StripDecoder.DecodeGrid(Render.Image(symbols), Origin).Failure);
    }

    [Fact]
    public void RejectsAWrongMarker()
    {
        var img = Render.Image(Samples.Frame());
        Assert.NotEqual(Samples.Frame(), StripDecoder.DecodeGrid(img, new StripGeometry(1, 0, 1)).Frame);
        var symbols = Samples.Frame().Symbols;
        symbols[1] = 63;
        Assert.Equal(DecodeFailure.BadMarker, StripDecoder.DecodeGrid(Render.Image(symbols), Origin).Failure);
    }

    [Fact]
    public void RejectsAGridOffTheImage()
    {
        var o = new Render.Options { Width = 40 }; // narrower than the 48 px grid
        Assert.Equal(DecodeFailure.OffImage, StripDecoder.DecodeGrid(Render.Image(Samples.Frame(), o: o), Origin).Failure);
        Assert.Null(StripDecoder.Symbols(new RgbImage(4, 4), Origin));
    }

    [Fact]
    public void RejectsFlatCalibration()
    {
        var o = new Render.Options { Colour = _ => 128 };
        Assert.Null(StripDecoder.Symbols(Render.Image(Samples.Frame(), o: o), Origin));
        Assert.Null(StripDecoder.Calibration.From([]));
    }

    [Fact]
    public void FindsNothingInAnEmptyImage()
    {
        Assert.Null(StripDecoder.Locate(new RgbImage(100, 50)));
        Assert.Empty(StripDecoder.Candidates(new RgbImage(100, 50)));
    }

    [Fact]
    public void RejectsAMarkerCutOffAtTheEdge()
    {
        var img = new RgbImage(10, 4);
        img.Fill(0, 0, 4, 4, (255, 0, 255));
        img.Fill(4, 0, 4, 4, (0, 255, 0));
        img.Fill(8, 0, 2, 4, (0, 255, 255));
        Assert.Empty(StripDecoder.Candidates(img));
    }

    [Fact]
    public void RejectsATinyMagentaSpeck()
    {
        var img = new RgbImage(10, 4);
        img.Set(3, 1, (255, 0, 255));
        Assert.Empty(StripDecoder.Candidates(img));
    }

    [Fact]
    public void LimitsCandidates()
    {
        var img = new RgbImage(64, 64);
        for (int row = 0; row < 8; row++)
        {
            int y = row * 8;
            img.Fill(0, y, 4, 4, (255, 0, 255));
            img.Fill(4, y, 4, 4, (0, 255, 0));
            img.Fill(8, y, 4, 4, (0, 255, 255));
            img.Fill(12, y, 4, 4, (255, 255, 0));
        }
        Assert.Equal(3, StripDecoder.Candidates(img, limit: 3).Count);
    }

    [Fact]
    public void ReadsBgraCaptures()
    {
        var img = Render.Image(Samples.Frame());
        var bytes = new byte[img.Width * img.Height * 4];
        for (int y = 0; y < img.Height; y++)
            for (int x = 0; x < img.Width; x++)
            {
                var p = img.Rgb(x, y);
                int i = (y * img.Width + x) * 4;
                (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]) = ((byte)p.B, (byte)p.G, (byte)p.R, 255);
            }
        var bgra = new BgraPixels(bytes, img.Width, img.Height, img.Width * 4);
        Assert.Equal(Samples.Frame(), StripDecoder.Locate(bgra)?.Frame);
    }

    // The real thing

    /// <summary>
    /// Screenshot of a version 1 strip from the game (WoW Forever, Bartender4). Real pixels: the
    /// marker and calibration still read, and the old version is recognised and rejected.
    /// </summary>
    [Fact]
    public void RejectsTheVersion1InGameScreenshot()
    {
        var img = Fixtures.Png("ingame-strip-v1.png");
        var g = StripDecoder.Candidates(img)[0];
        Assert.Equal(new StripGeometry(0, 0, 4), g);
        Assert.Equal(DecodeFailure.BadVersion(1), StripDecoder.DecodeGrid(img, g).Failure);
        Assert.Null(StripDecoder.Locate(img));
        Assert.Equal(DecodeFailure.BadVersion(1), StripDecoder.Search(img).Result.Failure);
    }

    [Fact]
    public void SearchReportsAMissingMarker() =>
        Assert.Equal(DecodeFailure.NoMarker, StripDecoder.Search(new RgbImage(100, 50)).Result.Failure);

    [Fact]
    public void SearchReportsABadChecksum()
    {
        var symbols = Samples.Frame().Symbols;
        symbols[100] ^= 3;
        Assert.Equal(DecodeFailure.BadChecksum, StripDecoder.Search(Render.Image(symbols)).Result.Failure);
    }
}
