using System.Runtime.InteropServices;
using StbImageWriteSharp;

namespace WoWBarsHelper.Core.Icons;

public sealed class CascException(int code) : Exception($"CascLib error {code}")
{
    public int Code { get; } = code;
}

/// <summary>
/// Reads files by FileDataID from a local install through CascLib (the native CascBridge
/// library built from helper/Vendor/CascLib). Mirrors CascStorage in helper/Sources/IconKit/IconStore.swift.
/// </summary>
public sealed partial class CascStorage : IDisposable
{
    const string Library = "CascBridge";

    // Paths go to CascLib as narrow strings; it is built without UNICODE on Windows.
    [LibraryImport(Library, EntryPoint = "casc_bridge_open", StringMarshalling = StringMarshalling.Utf8)]
    private static partial IntPtr Open(string path, out int error);

    [LibraryImport(Library, EntryPoint = "casc_bridge_read")]
    private static partial int Read(IntPtr storage, uint fileDataID, out IntPtr data, out nuint size);

    [LibraryImport(Library, EntryPoint = "casc_bridge_free")]
    private static partial void Free(IntPtr data);

    [LibraryImport(Library, EntryPoint = "casc_bridge_close")]
    private static partial void Close(IntPtr storage);

    IntPtr handle;

    public CascStorage(string path)
    {
        handle = Open(path, out int error);
        if (handle == IntPtr.Zero) throw new CascException(error);
    }

    public byte[] Read(uint fileDataID)
    {
        ObjectDisposedException.ThrowIf(handle == IntPtr.Zero, this);
        int code = Read(handle, fileDataID, out IntPtr data, out nuint size);
        if (code != 0 || data == IntPtr.Zero) throw new CascException(code);
        try
        {
            var bytes = new byte[(int)size];
            Marshal.Copy(data, bytes, 0, bytes.Length);
            return bytes;
        }
        finally
        {
            Free(data);
        }
    }

    public void Dispose()
    {
        if (handle == IntPtr.Zero) return;
        Close(handle);
        handle = IntPtr.Zero;
    }
}

/// <summary>
/// Extracts icons from the install on demand and caches them as PNG files, one folder per
/// client version. Thread-safe; calls block while extracting. Mirrors IconStore.swift.
/// </summary>
public sealed class IconStore(
    WoWInstall install, string cacheRoot, Func<WoWInstall, Func<uint, byte[]>>? reader = null)
{
    public WoWInstall Install { get; } = install;
    public string Directory { get; } = Path.Combine(cacheRoot, $"{install.Product}-{install.Version}");

    readonly Lock gate = new();
    readonly HashSet<int> failed = [];
    readonly Func<WoWInstall, Func<uint, byte[]>> openStorage = reader ?? (i =>
    {
        // Kept open for the store's lifetime, like the macOS helper's.
        var storage = new CascStorage(i.StoragePath);
        return storage.Read;
    });
    Func<uint, byte[]>? readFile;

    public string CachedPath(int id) => Path.Combine(Directory, $"{id}.png");

    /// <summary>
    /// Returns the PNG path for an icon, extracting it first if needed. Null when the icon cannot
    /// be read or decoded (failures are remembered and not retried).
    /// </summary>
    public string? Png(int id)
    {
        if (id <= 0) return null;
        string path = CachedPath(id);
        if (File.Exists(path)) return path;
        lock (gate)
        {
            if (failed.Contains(id)) return null;
            if (File.Exists(path)) return path;
            try
            {
                readFile ??= openStorage(Install);
                var image = Blp.Decode(readFile((uint)id));
                System.IO.Directory.CreateDirectory(Directory);
                PngFile.Write(image, path);
                return path;
            }
            catch (Exception e) when (e is CascException or BlpException or IOException or UnauthorizedAccessException)
            {
                failed.Add(id);
                return null;
            }
        }
    }
}

public static class PngFile
{
    /// <summary>Writes an RGBA image as PNG, through a temporary file so readers never see half a file.</summary>
    public static void Write(RgbaImage image, string path)
    {
        string temp = path + ".tmp";
        using (var stream = File.Create(temp))
            new ImageWriter().WritePng(image.Pixels, image.Width, image.Height, ColorComponents.RedGreenBlueAlpha, stream);
        File.Move(temp, path, overwrite: true);
    }
}
