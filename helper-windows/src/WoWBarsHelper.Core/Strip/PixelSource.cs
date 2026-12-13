namespace WoWBarsHelper.Core.Strip;

// Mirrors helper/Sources/StripKit/PixelSource.swift.

public readonly record struct Rgb(int R, int G, int B);

/// <summary>Read-only access to a captured image in 8-bit RGB.</summary>
public interface IPixelSource
{
    int Width { get; }
    int Height { get; }
    Rgb Rgb(int x, int y);
}

/// <summary>BGRA pixels in memory (the Windows.Graphics.Capture format).</summary>
public readonly struct BgraPixels(ReadOnlyMemory<byte> data, int width, int height, int bytesPerRow) : IPixelSource
{
    public int Width => width;
    public int Height => height;

    public Rgb Rgb(int x, int y)
    {
        var p = data.Span.Slice(y * bytesPerRow + x * 4, 3);
        return new Rgb(p[2], p[1], p[0]);
    }
}

/// <summary>An owned RGB image, used by tests and for decoded fixtures.</summary>
public sealed class RgbImage : IPixelSource
{
    public int Width { get; }
    public int Height { get; }
    readonly byte[] pixels; // r, g, b per pixel

    public RgbImage(int width, int height, (int R, int G, int B) fill = default)
    {
        Width = width;
        Height = height;
        pixels = new byte[width * height * 3];
        for (int i = 0; i < width * height; i++)
        {
            pixels[i * 3] = (byte)fill.R;
            pixels[i * 3 + 1] = (byte)fill.G;
            pixels[i * 3 + 2] = (byte)fill.B;
        }
    }

    RgbImage(RgbImage other)
    {
        Width = other.Width;
        Height = other.Height;
        pixels = (byte[])other.pixels.Clone();
    }

    public RgbImage Clone() => new(this);

    public Rgb Rgb(int x, int y)
    {
        int i = (y * Width + x) * 3;
        return new Rgb(pixels[i], pixels[i + 1], pixels[i + 2]);
    }

    public void Set(int x, int y, (int R, int G, int B) c)
    {
        if (x < 0 || y < 0 || x >= Width || y >= Height) return;
        int i = (y * Width + x) * 3;
        pixels[i] = (byte)Math.Clamp(c.R, 0, 255);
        pixels[i + 1] = (byte)Math.Clamp(c.G, 0, 255);
        pixels[i + 2] = (byte)Math.Clamp(c.B, 0, 255);
    }

    public void Fill(int x, int y, int w, int h, (int R, int G, int B) c)
    {
        for (int yy = y; yy < y + h; yy++)
            for (int xx = x; xx < x + w; xx++)
                Set(xx, yy, c);
    }
}
