using WoWBarsHelper.Core.Icons;

namespace WoWBarsHelper.Core.Tests.Icons;

/// <summary>Builds BLP2 files for tests. Mirrors IconKitTests/BLPTests.swift.</summary>
static class BlpFile
{
    public static byte[] Make(
        byte compression, byte alphaDepth, byte alphaType, int width, int height, byte[] mip, byte[]? palette = null)
    {
        var b = new List<byte>("BLP2"u8.ToArray());
        b.AddRange(Le32(1));
        b.AddRange([compression, alphaDepth, alphaType, 0]);
        b.AddRange(Le32((uint)width));
        b.AddRange(Le32((uint)height));
        b.AddRange(Le32(148 + 1024));
        b.AddRange(new byte[15 * 4]);
        b.AddRange(Le32((uint)mip.Length));
        b.AddRange(new byte[15 * 4]);
        var pal = new byte[1024];
        palette?.CopyTo(pal, 0);
        b.AddRange(pal);
        b.AddRange(mip);
        return [.. b];
    }

    public static byte[] Le32(uint v) => [(byte)v, (byte)(v >> 8), (byte)(v >> 16), (byte)(v >> 24)];

    public static byte[] Le16(int v) => [(byte)v, (byte)(v >> 8)];
}

public class BlpTests
{
    static BlpException Throws(byte[] data) => Assert.Throws<BlpException>(() => Blp.Decode(data));

    [Fact]
    public void RejectsNonBlp()
    {
        Assert.Equal(BlpError.NotBlp2, Throws("PNG!"u8.ToArray()).Error);
        Assert.Equal(BlpError.NotBlp2, Throws(new byte[200]).Error);
    }

    [Fact]
    public void RejectsTruncatedMips()
    {
        Assert.Equal(BlpError.Truncated, Throws(BlpFile.Make(3, 8, 0, 2, 2, [1, 2, 3])).Error);
        Assert.Equal(BlpError.Truncated, Throws(BlpFile.Make(2, 0, 0, 8, 8, [0, 0])).Error);
        Assert.Equal(BlpError.Truncated, Throws(BlpFile.Make(1, 8, 0, 4, 4, [0])).Error);
    }

    [Fact]
    public void RejectsAMipPastTheEnd()
    {
        var bytes = BlpFile.Make(3, 8, 0, 1, 1, [1, 2, 3, 4]);
        bytes[84] = 200; // mip size beyond the data
        Assert.Equal(BlpError.Truncated, Throws(bytes).Error);
    }

    [Fact]
    public void RejectsBadDimensions()
    {
        Assert.Equal(BlpError.Truncated, Throws(BlpFile.Make(3, 8, 0, 0, 1, [])).Error);
        Assert.Equal(BlpError.Truncated, Throws(BlpFile.Make(3, 8, 0, 5000, 1, [])).Error);
    }

    [Fact]
    public void RejectsUnknownFormats()
    {
        var jpeg = Throws(BlpFile.Make(0, 0, 0, 1, 1, [0]));
        Assert.Equal((BlpError.Unsupported, 0, 0), (jpeg.Error, jpeg.Compression, jpeg.AlphaType));
        var odd = Throws(BlpFile.Make(2, 8, 3, 4, 4, new byte[16]));
        Assert.Equal((BlpError.Unsupported, 2, 3), (odd.Error, odd.Compression, odd.AlphaType));
    }

    [Fact]
    public void DecodesRawBgra()
    {
        var img = Blp.Decode(BlpFile.Make(3, 8, 0, 2, 1, [10, 20, 30, 40, 1, 2, 3, 4]));
        Assert.Equal((2, 1), (img.Width, img.Height));
        Assert.Equal([30, 20, 10, 40], img.Pixel(0, 0));
        Assert.Equal([3, 2, 1, 4], img.Pixel(1, 0));
    }

    [Fact]
    public void DecodesPaletteWithEachAlphaDepth()
    {
        // BGRA: entry 0 is blue, entry 1 is green.
        byte[] palette = [255, 0, 0, 0, 0, 255, 0, 0];
        byte[] indices = [0, 1, 1, 0];

        var a8 = Blp.Decode(BlpFile.Make(1, 8, 0, 2, 2, [.. indices, 10, 20, 30, 40], palette));
        Assert.Equal([0, 0, 255, 10], a8.Pixel(0, 0));
        Assert.Equal([0, 255, 0, 20], a8.Pixel(1, 0));

        var a4 = Blp.Decode(BlpFile.Make(1, 4, 0, 2, 2, [.. indices, 0xF1, 0x08], palette));
        Assert.Equal(17, a4.Pixel(0, 0)[3]);
        Assert.Equal(255, a4.Pixel(1, 0)[3]);
        Assert.Equal(136, a4.Pixel(0, 1)[3]);
        Assert.Equal(0, a4.Pixel(1, 1)[3]);

        var a1 = Blp.Decode(BlpFile.Make(1, 1, 0, 2, 2, [.. indices, 0b0101], palette));
        Assert.Equal([255, 0, 255, 0], a1.Pixels.Where((_, i) => i % 4 == 3));

        var a0 = Blp.Decode(BlpFile.Make(1, 0, 0, 2, 2, indices, palette));
        Assert.Equal([0, 0, 255, 255], a0.Pixel(1, 1));
    }

    /// <summary>A DXT colour block: endpoints and 2-bit indices for 16 texels.</summary>
    static byte[] ColourBlock(int c0, int c1, int[] indices)
    {
        uint bits = 0;
        for (int i = 0; i < indices.Length; i++) bits |= (uint)indices[i] << (i * 2);
        return [.. BlpFile.Le16(c0), .. BlpFile.Le16(c1), .. BlpFile.Le32(bits)];
    }

    static int[] Indices(params int[] first) => [.. first, .. new int[16 - first.Length]];

    const int Red = 0xF800, Blue = 0x001F;

    [Fact]
    public void DecodesDxt1FourColourMode()
    {
        var img = Blp.Decode(BlpFile.Make(2, 0, 0, 4, 4, ColourBlock(Red, Blue, Indices(0, 1, 2, 3))));
        Assert.Equal([255, 0, 0, 255], img.Pixel(0, 0));
        Assert.Equal([0, 0, 255, 255], img.Pixel(1, 0));
        Assert.Equal([170, 0, 85, 255], img.Pixel(2, 0));
        Assert.Equal([85, 0, 170, 255], img.Pixel(3, 0));
    }

    [Fact]
    public void DecodesDxt1ThreeColourModeWithTransparency()
    {
        var block = ColourBlock(Blue, Red, Indices(2, 3));
        var opaque = Blp.Decode(BlpFile.Make(2, 0, 0, 4, 4, block));
        Assert.Equal([127, 0, 127, 255], opaque.Pixel(0, 0));
        Assert.Equal([0, 0, 0, 255], opaque.Pixel(1, 0));
        var alpha = Blp.Decode(BlpFile.Make(2, 1, 0, 4, 4, block));
        Assert.Equal([0, 0, 0, 0], alpha.Pixel(1, 0));
    }

    [Fact]
    public void DecodesDxt3ExplicitAlpha()
    {
        byte[] alpha = [0x50, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]; // texel 0 = 0, texel 1 = 5
        var img = Blp.Decode(BlpFile.Make(2, 8, 1, 4, 4, [.. alpha, .. ColourBlock(Red, Blue, [.. Enumerable.Repeat(1, 16)])]));
        Assert.Equal([0, 0, 255, 0], img.Pixel(0, 0));
        Assert.Equal([0, 0, 255, 85], img.Pixel(1, 0));
        Assert.Equal(255, img.Pixel(2, 0)[3]);
    }

    static byte[] AlphaBlock(byte a0, byte a1, ulong bits) =>
        [a0, a1, .. Enumerable.Range(0, 6).Select(k => (byte)(bits >> (8 * k)))];

    [Fact]
    public void DecodesDxt5InterpolatedAlpha()
    {
        // a0 > a1: eight-value table. Texel 0 index 0 (a0), texel 1 index 1 (a1), texel 2 index 2.
        var block = AlphaBlock(210, 70, 0 | 1 << 3 | 2 << 6);
        var img = Blp.Decode(BlpFile.Make(2, 8, 7, 4, 4, [.. block, .. ColourBlock(Red, Red, Indices())]));
        Assert.Equal(210, img.Pixel(0, 0)[3]);
        Assert.Equal(70, img.Pixel(1, 0)[3]);
        Assert.Equal(190, img.Pixel(2, 0)[3]); // (6*210 + 1*70) / 7
    }

    [Fact]
    public void Dxt5SixValueTableHasZeroAndFull()
    {
        // a0 <= a1: indices 6 and 7 are 0 and 255.
        var a = Blp.Dxt5Alpha(AlphaBlock(50, 100, 6 | 7 << 3 | 2 << 6), 0);
        Assert.Equal((0, 255), (a[0], a[1]));
        Assert.Equal(60, a[2]); // (4*50 + 1*100) / 5
    }

    [Fact]
    public void ClipsBlocksAtOddSizes()
    {
        var img = Blp.Decode(BlpFile.Make(2, 0, 0, 2, 3, ColourBlock(Red, Blue, Indices())));
        Assert.Equal(2 * 3 * 4, img.Pixels.Length);
        Assert.Equal([255, 0, 0, 255], img.Pixel(1, 2));
    }
}
