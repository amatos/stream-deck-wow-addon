namespace WoWBarsHelper.Core.Icons;

/// <summary>
/// The WoW install that owns a running client: its root folder, product and version.
/// Mirrors helper/Sources/IconKit/WoWInstall.swift.
/// </summary>
public sealed record WoWInstall(string Root, string Product, string Version)
{
    /// <summary>CascLib storage path: "&lt;root&gt;*&lt;product&gt;".</summary>
    public string StoragePath => Root + "*" + Product;

    /// <summary>Where the Battle.net launcher installs WoW by default.</summary>
    public const string DefaultRoot = @"C:\Program Files (x86)\World of Warcraft";

    /// <summary>
    /// Finds the install for a client executable (".../_retail_/Wow.exe"), then in each of
    /// <paramref name="fallbackRoots"/>. The product prefers the flavour folder's entry.
    /// </summary>
    public static WoWInstall? Locate(string? clientExe, IEnumerable<string> fallbackRoots)
    {
        var candidates = new List<(string Root, string? Flavour)>();
        if (Path.GetDirectoryName(clientExe) is { } flavourDir && Path.GetDirectoryName(flavourDir) is { } root)
            candidates.Add((root, Path.GetFileName(flavourDir)));
        candidates.AddRange(fallbackRoots.Select(r => (r, (string?)null)));
        foreach (var c in candidates)
        {
            string text;
            try
            {
                text = File.ReadAllText(Path.Combine(c.Root, ".build.info"));
            }
            catch (IOException)
            {
                continue;
            }
            catch (UnauthorizedAccessException)
            {
                continue;
            }
            var entries = BuildInfo.Parse(text).Where(e => e.GetValueOrDefault("Active") == "1").ToList();
            var flavourProduct = c.Flavour is null ? null : BuildInfo.ProductForFlavourFolder(c.Flavour);
            var entry = entries.FirstOrDefault(e => e.GetValueOrDefault("Product") == flavourProduct) ?? entries.FirstOrDefault();
            if (entry?.GetValueOrDefault("Product") is { Length: > 0 } product)
                return new WoWInstall(c.Root, product, entry.GetValueOrDefault("Version") ?? "unknown");
        }
        return null;
    }
}

/// <summary>Parses Blizzard's ".build.info" table: a "Name!TYPE:size|..." header, then rows.</summary>
public static class BuildInfo
{
    public static List<Dictionary<string, string>> Parse(string text)
    {
        var lines = text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length == 0) return [];
        var names = lines[0].Split('|').Select(n => n.Split('!')[0]).ToArray();
        return
        [
            .. lines.Skip(1).Select(line =>
            {
                var values = line.Split('|');
                var row = new Dictionary<string, string>();
                for (int i = 0; i < names.Length && i < values.Length; i++) row[names[i]] = values[i];
                return row;
            }),
        ];
    }

    /// <summary>Product codes for known flavour folders ("_forever_" -> "wowf").</summary>
    public static string? ProductForFlavourFolder(string folder) => folder switch
    {
        "_forever_" => "wowf",
        "_retail_" => "wow",
        "_classic_" => "wow_classic",
        "_classic_era_" => "wow_classic_era",
        "_ptr_" => "wowt",
        "_beta_" => "wow_beta",
        _ => null,
    };
}
