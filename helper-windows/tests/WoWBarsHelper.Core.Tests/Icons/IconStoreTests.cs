using StbImageSharp;
using WoWBarsHelper.Core.Icons;

namespace WoWBarsHelper.Core.Tests.Icons;

/// <summary>A fresh folder under the system temp directory, deleted on dispose.</summary>
sealed class TempDir : IDisposable
{
    public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid().ToString());

    public void Dispose()
    {
        if (Directory.Exists(Path)) Directory.Delete(Path, recursive: true);
    }
}

public class BuildInfoTests
{
    const string Sample = """
        Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|Version!STRING:0|Product!STRING:0
        us|0|aaa|1.15.7.1|wow_classic_era
        us|1|bbb|1.60.1.70888|wowf
        """;

    [Fact]
    public void ParsesRowsByColumnName()
    {
        var rows = BuildInfo.Parse(Sample);
        Assert.Equal(2, rows.Count);
        Assert.Equal("wowf", rows[1]["Product"]);
        Assert.Equal("1.60.1.70888", rows[1]["Version"]);
        Assert.Equal("0", rows[0]["Active"]);
    }

    [Fact]
    public void ParsesEmptyText() => Assert.Empty(BuildInfo.Parse(""));

    [Theory]
    [InlineData("_forever_", "wowf")]
    [InlineData("_retail_", "wow")]
    [InlineData("_classic_", "wow_classic")]
    [InlineData("_classic_era_", "wow_classic_era")]
    [InlineData("_ptr_", "wowt")]
    [InlineData("_beta_", "wow_beta")]
    [InlineData("Data", null)]
    public void MapsFlavourFolders(string folder, string? product) =>
        Assert.Equal(product, BuildInfo.ProductForFlavourFolder(folder));

    [Fact]
    public void LocatesAnInstallFromTheClientExe()
    {
        using var root = new TempDir();
        Directory.CreateDirectory(Path.Combine(root.Path, "_classic_era_"));
        File.WriteAllText(Path.Combine(root.Path, ".build.info"), Sample.Replace("us|0|", "us|1|"));

        var install = WoWInstall.Locate(Path.Combine(root.Path, "_classic_era_", "WowClassic.exe"), [])!;
        Assert.Equal(root.Path, install.Root);
        Assert.Equal("wow_classic_era", install.Product);
        Assert.Equal("1.15.7.1", install.Version);
        Assert.Equal(root.Path + "*wow_classic_era", install.StoragePath);
    }

    [Fact]
    public void FallsBackToTheFirstActiveEntryAndOtherRoots()
    {
        using var empty = new TempDir();
        using var root = new TempDir();
        Directory.CreateDirectory(root.Path);
        File.WriteAllText(Path.Combine(root.Path, ".build.info"), Sample);

        var install = WoWInstall.Locate(null, [empty.Path, root.Path])!;
        Assert.Equal(new WoWInstall(root.Path, "wowf", "1.60.1.70888"), install);
        Assert.Null(WoWInstall.Locate(null, [empty.Path]));
    }

    [Fact]
    public void SkipsAnInstallWithNoActiveProduct()
    {
        using var root = new TempDir();
        Directory.CreateDirectory(root.Path);
        File.WriteAllText(Path.Combine(root.Path, ".build.info"), Sample.Replace("us|1|", "us|0|"));
        Assert.Null(WoWInstall.Locate(null, [root.Path]));
    }
}

public class IconStoreTests
{
    static readonly WoWInstall Install = new("/nonexistent", "wowf", "1.2.3");

    static byte[] RawBlp() => BlpFile.Make(3, 8, 0, 2, 2, [.. Enumerable.Repeat((byte)200, 16)]);

    [Fact]
    public void ExtractsCachesAndReusesIcons()
    {
        using var cache = new TempDir();
        int opens = 0, reads = 0;
        var store = new IconStore(Install, cache.Path, _ =>
        {
            opens++;
            return _ =>
            {
                reads++;
                return RawBlp();
            };
        });
        var path = store.Png(42)!;
        Assert.Equal("42.png", Path.GetFileName(path));
        Assert.Equal("wowf-1.2.3", Path.GetFileName(Path.GetDirectoryName(path)));
        Assert.Equal(path, store.Png(42));
        Assert.NotNull(store.Png(43));
        Assert.Equal((1, 2), (opens, reads));

        using var stream = File.OpenRead(path);
        var image = ImageResult.FromStream(stream, ColorComponents.RedGreenBlueAlpha);
        Assert.Equal((2, 2), (image.Width, image.Height));
        Assert.Equal([200, 200, 200, 200], image.Data[..4]);
    }

    [Fact]
    public void RemembersFailures()
    {
        using var cache = new TempDir();
        int reads = 0;
        var store = new IconStore(Install, cache.Path, _ => _ =>
        {
            reads++;
            return "nope"u8.ToArray();
        });
        Assert.Null(store.Png(7));
        Assert.Null(store.Png(7));
        Assert.Equal(1, reads);
    }

    [Fact]
    public void IgnoresIconZero()
    {
        using var cache = new TempDir();
        Assert.Null(new IconStore(Install, cache.Path, _ => _ => []).Png(0));
    }

    /// <summary>Goes through the real CascBridge library: P/Invoke loads it and opening fails cleanly.</summary>
    [Fact]
    public void ReportsStorageThatCannotOpen()
    {
        using var cache = new TempDir();
        Assert.Null(new IconStore(Install, cache.Path).Png(136048));
        var e = Assert.Throws<CascException>(() => new CascStorage("/nonexistent*wowf"));
        Assert.NotEqual(0, e.Code);
    }

    /// <summary>Reads a real icon when WoW is installed in its default place on this machine.</summary>
    [InstalledFact]
    public void ExtractsARealIconFromTheInstall()
    {
        var install = WoWInstall.Locate(null, InstalledFactAttribute.Roots)!;
        using var storage = new CascStorage(install.StoragePath);
        var image = Blp.Decode(storage.Read(136048));
        Assert.Equal((64, 64), (image.Width, image.Height));
        // A real icon has varied, mostly opaque pixels.
        Assert.True(image.Pixels.Where((_, i) => i % 4 == 3).Count(a => a == 255) > 3000);
        Assert.True(image.Pixels.Distinct().Count() > 50);
        Assert.Throws<CascException>(() => storage.Read(0xFFFFFF0));
        storage.Dispose();
        Assert.Throws<ObjectDisposedException>(() => storage.Read(136048));
    }
}

/// <summary>A test that needs a WoW install in a default location; reported as skipped without one.</summary>
public sealed class InstalledFactAttribute : FactAttribute
{
    public static readonly string[] Roots = [WoWInstall.DefaultRoot, "/Applications/World of Warcraft"];

    public InstalledFactAttribute()
    {
        if (!Roots.Any(r => File.Exists(Path.Combine(r, ".build.info")))) Skip = "No WoW install in a default location";
    }
}
