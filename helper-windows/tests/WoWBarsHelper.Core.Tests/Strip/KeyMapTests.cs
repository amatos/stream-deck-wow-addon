using System.Runtime.CompilerServices;
using WoWBarsHelper.Core.Strip;
using static WoWBarsHelper.Core.Strip.KeyMap;

namespace WoWBarsHelper.Core.Tests.Strip;

public class KeyMapTests
{
    [Theory]
    [InlineData(0, 0x61, Modifiers.Control | Modifiers.Shift, "CTRL-SHIFT-NUMPAD1")]
    [InlineData(23, 0x6A, Modifiers.Control, "CTRL-NUMPADMULTIPLY")]
    [InlineData(33, 0x60, Modifiers.Shift, "SHIFT-NUMPAD0")]
    [InlineData(47, 0x6A, Modifiers.None, "NUMPADMULTIPLY")]
    [InlineData(48, 0x61, Modifiers.Meta, "META-NUMPAD1")]
    [InlineData(58, 0x6F, Modifiers.Meta, "META-NUMPADDIVIDE")]
    public void MatchesTheSpecTable(int slot, int virtualKey, Modifiers modifiers, string name) =>
        Assert.Equal(new Key((ushort)virtualKey, modifiers, name), ForSlot(slot));

    [Fact]
    public void CoversAllSlotsWithUniqueBindings()
    {
        var names = Enumerable.Range(0, 60).Select(s => ForSlot(s)!.Value.BindingName).ToList();
        Assert.Equal(60, names.Distinct().Count());
    }

    [Fact]
    public void NeverUsesAlt()
    {
        for (int slot = 0; slot < 60; slot++) Assert.False(ForSlot(slot)!.Value.Modifiers.HasFlag(Modifiers.Alt));
    }

    [Fact]
    public void RejectsOutOfRangeSlots()
    {
        Assert.Null(ForSlot(-1));
        Assert.Null(ForSlot(60));
    }

    [Fact]
    public void ListsModifierKeysInPressOrder()
    {
        Assert.Equal([0xA2, 0xA0], ModifierKeys(Modifiers.Shift | Modifiers.Control));
        Assert.Empty(ModifierKeys(Modifiers.None));
        Assert.Equal([0xA4, 0x5B], ModifierKeys(Modifiers.Meta | Modifiers.Alt));
    }

    /// <summary>The addon's Bindings.lua must bind exactly these names.</summary>
    [Fact]
    public void AgreesWithTheAddonBindings()
    {
        var lua = File.ReadAllText(Path.Combine(ThisDirectory(), "../../../../addon/StreamDeckBars/Bindings.lua"));
        Assert.Contains("""Bindings.PREFIXES = { "CTRL-SHIFT-", "CTRL-", "SHIFT-", "", "META-" }""", lua);
        foreach (var name in KeyNames) Assert.Contains($"\"{name}\"", lua);
    }

    static string ThisDirectory([CallerFilePath] string path = "") => Path.GetDirectoryName(path)!;
}
