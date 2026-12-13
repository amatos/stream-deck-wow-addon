namespace WoWBarsHelper.Core.Icons;

/// <summary>An 8-bit RGBA image.</summary>
public sealed record RgbaImage(int Width, int Height, byte[] Pixels) // r, g, b, a per pixel
{
    public byte[] Pixel(int x, int y) => Pixels[((y * Width + x) * 4)..((y * Width + x) * 4 + 4)];
}

public enum BlpError { NotBlp2, Truncated, Unsupported }

public sealed class BlpException(BlpError error, int compression = 0, int alphaType = 0)
    : Exception($"BLP: {error} (compression {compression}, alpha type {alphaType})")
{
    public BlpError Error { get; } = error;
    public int Compression { get; } = compression;
    public int AlphaType { get; } = alphaType;
}

/// <summary>
/// Decodes the first mip level of Blizzard BLP2 textures (WoW icons).
/// Mirrors helper/Sources/IconKit/BLP.swift.
/// </summary>
public static class Blp
{
    const int HeaderSize = 148;
    const int PaletteSize = 1024;

    public static RgbaImage Decode(ReadOnlySpan<byte> b)
    {
        if (b.Length < HeaderSize || b[0] != 0x42 || b[1] != 0x4C || b[2] != 0x50 || b[3] != 0x32)
            throw new BlpException(BlpError.NotBlp2);
        int compression = b[8];
        int alphaDepth = b[9];
        int alphaType = b[10];
        long width = U32(b, 12);
        long height = U32(b, 16);
        long offset = U32(b, 20);
        long size = U32(b, 84);
        if (width is <= 0 or > 4096 || height is <= 0 or > 4096 || offset + size > b.Length)
            throw new BlpException(BlpError.Truncated);
        int w = (int)width, h = (int)height;
        var mip = b.Slice((int)offset, (int)size);

        switch (compression)
        {
            case 1:
                if (b.Length < HeaderSize + PaletteSize) throw new BlpException(BlpError.Truncated);
                return Palette(mip, b.Slice(HeaderSize, PaletteSize), w, h, alphaDepth);
            case 2:
                Dxt format = (alphaDepth, alphaType) switch
                {
                    (0 or 1, _) => alphaDepth > 0 ? Dxt.Dxt1Alpha : Dxt.Dxt1,
                    (_, 1) => Dxt.Dxt3,
                    (_, 7) => Dxt.Dxt5,
                    _ => throw new BlpException(BlpError.Unsupported, compression, alphaType),
                };
                return DecodeDxt(mip, w, h, format);
            case 3:
                if (mip.Length < w * h * 4) throw new BlpException(BlpError.Truncated);
                var raw = new byte[w * h * 4];
                for (int i = 0; i < w * h; i++)
                {
                    raw[i * 4] = mip[i * 4 + 2];
                    raw[i * 4 + 1] = mip[i * 4 + 1];
                    raw[i * 4 + 2] = mip[i * 4];
                    raw[i * 4 + 3] = mip[i * 4 + 3];
                }
                return new RgbaImage(w, h, raw);
            default:
                throw new BlpException(BlpError.Unsupported, compression, alphaType);
        }
    }

    static uint U32(ReadOnlySpan<byte> b, int i) =>
        (uint)(b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24);

    static int U16(ReadOnlySpan<byte> b, int i) => b[i] | b[i + 1] << 8;

    // Palette

    static RgbaImage Palette(ReadOnlySpan<byte> mip, ReadOnlySpan<byte> palette, int width, int height, int alphaDepth)
    {
        int n = width * height;
        int alphaBytes = (n * alphaDepth + 7) / 8;
        if (mip.Length < n + alphaBytes) throw new BlpException(BlpError.Truncated);
        var px = new byte[n * 4];
        for (int i = 0; i < n; i++)
        {
            int p = mip[i] * 4;
            px[i * 4] = palette[p + 2];
            px[i * 4 + 1] = palette[p + 1];
            px[i * 4 + 2] = palette[p];
            px[i * 4 + 3] = Alpha(mip, i, n, alphaDepth);
        }
        return new RgbaImage(width, height, px);
    }

    static byte Alpha(ReadOnlySpan<byte> mip, int i, int @base, int depth) => depth switch
    {
        1 => (byte)(((mip[@base + i / 8] >> (i % 8)) & 1) == 1 ? 255 : 0),
        4 => (byte)(((mip[@base + i / 2] >> (i % 2 * 4)) & 0xF) * 17),
        8 => mip[@base + i],
        _ => 255,
    };

    // DXT

    enum Dxt { Dxt1, Dxt1Alpha, Dxt3, Dxt5 }

    static RgbaImage DecodeDxt(ReadOnlySpan<byte> mip, int width, int height, Dxt format)
    {
        int blockSize = format is Dxt.Dxt1 or Dxt.Dxt1Alpha ? 8 : 16;
        bool explicitAlpha = format is Dxt.Dxt3 or Dxt.Dxt5;
        int bw = (width + 3) / 4;
        int bh = (height + 3) / 4;
        if (mip.Length < bw * bh * blockSize) throw new BlpException(BlpError.Truncated);
        var px = new byte[width * height * 4];
        var alphas = new byte[16];
        for (int by = 0; by < bh; by++)
            for (int bx = 0; bx < bw; bx++)
            {
                int block = (by * bw + bx) * blockSize;
                if (format == Dxt.Dxt3)
                    for (int i = 0; i < 16; i++) alphas[i] = (byte)(((mip[block + i / 2] >> (i % 2 * 4)) & 0xF) * 17);
                else if (format == Dxt.Dxt5)
                    Dxt5Alpha(mip, block).CopyTo(alphas, 0);
                var colours = ColourBlock(
                    mip, explicitAlpha ? block + 8 : block, threeColourMode: !explicitAlpha,
                    transparentBlack: format == Dxt.Dxt1Alpha);
                for (int i = 0; i < 16; i++)
                {
                    int x = bx * 4 + i % 4;
                    int y = by * 4 + i / 4;
                    if (x >= width || y >= height) continue;
                    var c = colours[i];
                    int o = (y * width + x) * 4;
                    px[o] = c.R;
                    px[o + 1] = c.G;
                    px[o + 2] = c.B;
                    px[o + 3] = explicitAlpha ? alphas[i] : c.A;
                }
            }
        return new RgbaImage(width, height, px);
    }

    static (int R, int G, int B) Rgb565(int v)
    {
        int r = (v >> 11) & 31, g = (v >> 5) & 63, b = v & 31;
        return ((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2));
    }

    /// <summary>Returns 16 RGBA texels for a DXT colour block.</summary>
    static (byte R, byte G, byte B, byte A)[] ColourBlock(
        ReadOnlySpan<byte> m, int at, bool threeColourMode, bool transparentBlack)
    {
        int v0 = U16(m, at), v1 = U16(m, at + 2);
        var c0 = Rgb565(v0);
        var c1 = Rgb565(v1);
        var palette = new (int R, int G, int B, int A)[4];
        palette[0] = (c0.R, c0.G, c0.B, 255);
        palette[1] = (c1.R, c1.G, c1.B, 255);
        if (v0 > v1 || !threeColourMode)
        {
            palette[2] = ((2 * c0.R + c1.R) / 3, (2 * c0.G + c1.G) / 3, (2 * c0.B + c1.B) / 3, 255);
            palette[3] = ((c0.R + 2 * c1.R) / 3, (c0.G + 2 * c1.G) / 3, (c0.B + 2 * c1.B) / 3, 255);
        }
        else
        {
            palette[2] = ((c0.R + c1.R) / 2, (c0.G + c1.G) / 2, (c0.B + c1.B) / 2, 255);
            palette[3] = (0, 0, 0, transparentBlack ? 0 : 255);
        }
        uint bits = U32(m, at + 4);
        var texels = new (byte, byte, byte, byte)[16];
        for (int i = 0; i < 16; i++)
        {
            var p = palette[(bits >> (i * 2)) & 3];
            texels[i] = ((byte)p.R, (byte)p.G, (byte)p.B, (byte)p.A);
        }
        return texels;
    }

    internal static byte[] Dxt5Alpha(ReadOnlySpan<byte> m, int at)
    {
        int a0 = m[at], a1 = m[at + 1];
        var table = new int[8];
        table[0] = a0;
        table[1] = a1;
        if (a0 > a1)
        {
            for (int k = 1; k <= 6; k++) table[k + 1] = ((7 - k) * a0 + k * a1) / 7;
        }
        else
        {
            for (int k = 1; k <= 4; k++) table[k + 1] = ((5 - k) * a0 + k * a1) / 5;
            table[6] = 0;
            table[7] = 255;
        }
        ulong bits = 0;
        for (int k = 0; k < 6; k++) bits |= (ulong)m[at + 2 + k] << (8 * k);
        var alphas = new byte[16];
        for (int i = 0; i < 16; i++) alphas[i] = (byte)table[(bits >> (3 * i)) & 7];
        return alphas;
    }
}
