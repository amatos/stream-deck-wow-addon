using WoWBarsHelper.Core.Strip;

namespace WoWBarsHelper.Core.Tests.Strip;

public class CountReaderTests
{
    static readonly StripGeometry G = new(0, 0, 1);
    static readonly int FirstCountTop = Spec.CountAreaY + Spec.CountLineHeight + 2;

    static StripFrame Frame(int counted) => Samples.Frame(7, [.. Enumerable.Range(10, counted)]);

    static int?[] CountsOf(StripFrame f, int from, int to) => [.. f.Slots[from..to].Select(s => s.Count)];

    [Fact]
    public void LearnsTenTemplates()
    {
        var reader = CountReader.Create(Render.Image(Frame(0)), G)!;
        Assert.Equal(10, reader.Templates.Count);
        Assert.All(reader.Templates, t => Assert.Equal(3, t.Width));
    }

    [Fact]
    public void NeedsTheReferenceLine() =>
        Assert.Null(CountReader.Create(Render.Image(Frame(0), o: new Render.Options { DrawReference = false }), G));

    [Fact]
    public void ReadsSingleAndMultiDigitCounts()
    {
        int?[] counts = [0, 7, 20, 1234, 99];
        var decoded = StripDecoder.Locate(Render.Image(Frame(5), counts))!.Value.Frame;
        Assert.Equal(counts, CountsOf(decoded, 10, 15));
    }

    [Fact]
    public void ReadsCountsOnLaterLines()
    {
        int?[] counts = [.. Enumerable.Range(0, 14).Select(i => (int?)(i * 3))];
        var o = new Render.Options { Height = 200 };
        var decoded = StripDecoder.Locate(Render.Image(Frame(14), counts, o))!.Value.Frame;
        Assert.Equal(counts, CountsOf(decoded, 10, 24));
    }

    [Fact]
    public void EmptyCellIsNull()
    {
        var decoded = StripDecoder.Locate(Render.Image(Frame(2), [5, null]))!.Value.Frame;
        Assert.Equal(5, decoded.Slots[10].Count);
        Assert.Null(decoded.Slots[11].Count);
    }

    [Fact]
    public void UnknownGlyphIsNull()
    {
        var img = Render.Image(Frame(1), [null]);
        // A 2-wide blob matches no template width.
        img.Fill(0, FirstCountTop, 2, 5, (255, 255, 255));
        Assert.Null(CountReader.Create(img, G)!.ReadCell(img, 0));
    }

    [Fact]
    public void ToleratesASinglePixelDifference()
    {
        var img = Render.Image(Frame(1), [8]);
        img.Set(1, FirstCountTop + 1, (255, 255, 255)); // fill 8's top hole
        Assert.Equal(8, CountReader.Create(img, G)!.ReadCell(img, 0));
    }

    [Fact]
    public void ToleratesTwoPixelsButNotThree()
    {
        Assert.Equal(2, CountReader.Tolerance(21));
        Assert.Equal(5, CountReader.Tolerance(100));
        var baseImg = Render.Image(Frame(1), [7]);
        var reader = CountReader.Create(baseImg, G)!;
        var two = baseImg.Clone();
        two.Set(0, FirstCountTop + 4, (255, 255, 255));
        two.Set(2, FirstCountTop + 4, (255, 255, 255)); // 7's bottom row widened
        Assert.Equal(7, reader.ReadCell(two, 0));
        var three = two.Clone();
        three.Set(0, FirstCountTop + 2, (255, 255, 255));
        Assert.Null(reader.ReadCell(three, 0));
    }

    [Fact]
    public void RejectsTooManyGlyphs()
    {
        var img = Render.Image(Frame(1), [null]);
        // Eight 1-wide glyphs fit in a 25 px cell.
        for (int i = 0; i < 8; i++) img.Fill(i * 3, FirstCountTop, 1, 5, (255, 255, 255));
        Assert.Null(CountReader.Create(img, G)!.ReadCell(img, 0));
    }

    [Fact]
    public void GlyphsOfAnOffImageRectIsEmpty()
    {
        var img = new RgbImage(10, 10);
        Assert.Empty(CountReader.Glyphs(img, new CountReader.Rect(20, 20, 5, 5)));
        Assert.Empty(CountReader.Glyphs(img, new CountReader.Rect(-1, 0, 5, 5)));
    }
}
