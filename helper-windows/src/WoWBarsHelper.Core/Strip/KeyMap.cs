namespace WoWBarsHelper.Core.Strip;

/// <summary>
/// The keys the addon binds for each slot (docs/strip-format.md §9), as Windows virtual-key codes
/// and modifiers. Pure data; the app turns these into input. Mirrors helper/Sources/StripKit/KeyMap.swift.
/// </summary>
/// <remarks>
/// Bar 5 uses META, which §9 verifies only on macOS. Whether WoW on Windows accepts META (the
/// Windows key) is unverified; see issue #21.
/// </remarks>
public static class KeyMap
{
    [Flags]
    public enum Modifiers
    {
        None = 0,
        Control = 1,
        Shift = 2,
        Alt = 4,
        Meta = 8,
    }

    /// <param name="VirtualKey">Windows virtual-key code of the keypad key.</param>
    /// <param name="BindingName">The WoW binding name, e.g. "CTRL-SHIFT-NUMPAD1".</param>
    public readonly record struct Key(ushort VirtualKey, Modifiers Modifiers, string BindingName);

    /// <summary>Keypad keys for buttons 1...12 (VK_NUMPAD1 ... VK_NUMPAD9, VK_NUMPAD0, VK_DIVIDE, VK_MULTIPLY).</summary>
    public static readonly ushort[] VirtualKeys = [0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x60, 0x6F, 0x6A];

    internal static readonly string[] KeyNames =
    [
        "NUMPAD1", "NUMPAD2", "NUMPAD3", "NUMPAD4", "NUMPAD5", "NUMPAD6",
        "NUMPAD7", "NUMPAD8", "NUMPAD9", "NUMPAD0", "NUMPADDIVIDE", "NUMPADMULTIPLY",
    ];

    /// <summary>Modifiers for bars 1...5. Bar 4 uses bare keypad keys, bar 5 META.</summary>
    public static readonly Modifiers[] BarModifiers =
        [Modifiers.Control | Modifiers.Shift, Modifiers.Control, Modifiers.Shift, Modifiers.None, Modifiers.Meta];

    internal static readonly string[] BarPrefixes = ["CTRL-SHIFT-", "CTRL-", "SHIFT-", "", "META-"];

    /// <summary>Virtual-key codes of the left modifier keys, in press order.</summary>
    public static readonly (Modifiers Modifier, ushort VirtualKey)[] ModifierVirtualKeys =
    [
        (Modifiers.Control, 0xA2), // VK_LCONTROL
        (Modifiers.Shift, 0xA0), // VK_LSHIFT
        (Modifiers.Alt, 0xA4), // VK_LMENU
        (Modifiers.Meta, 0x5B), // VK_LWIN
    ];

    /// <summary>Key for a 0-based strip slot, or null when out of range.</summary>
    public static Key? ForSlot(int slot)
    {
        if (Spec.BarButton(slot) is not var (bar, button)) return null;
        return new Key(VirtualKeys[button - 1], BarModifiers[bar - 1], BarPrefixes[bar - 1] + KeyNames[button - 1]);
    }

    /// <summary>Virtual-key codes of the modifiers to hold, in press order.</summary>
    public static ushort[] ModifierKeys(Modifiers m) =>
        [.. ModifierVirtualKeys.Where(k => m.HasFlag(k.Modifier)).Select(k => k.VirtualKey)];
}
