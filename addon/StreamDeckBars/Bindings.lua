-- Override keybinds for bars 1-5 (docs/strip-format.md §9).
local _, ns = ...

local Bindings = {}
ns.Bindings = Bindings

-- Bar 4 has no modifier: bare keypad keys, which have no physical key to press by accident.
-- Bar 5 avoids a bare ALT, WoW's self-cast modifier. On macOS it uses Command (META).
-- Elsewhere WoW doesn't receive META, so it uses ALT-CTRL: holding Ctrl as well stops
-- self-cast. WoW only matches modifiers written in the order ALT-CTRL-SHIFT.
Bindings.PREFIXES = { "CTRL-SHIFT-", "CTRL-", "SHIFT-", "" }
Bindings.BAR5_MAC = "META-"
Bindings.BAR5_OTHER = "ALT-CTRL-"
Bindings.KEYS = {
  "NUMPAD1", "NUMPAD2", "NUMPAD3", "NUMPAD4", "NUMPAD5", "NUMPAD6",
  "NUMPAD7", "NUMPAD8", "NUMPAD9", "NUMPAD0", "NUMPADDIVIDE", "NUMPADMULTIPLY",
}

-- Name of the hidden button NumLock is bound to off macOS.
Bindings.NOOP_BUTTON = "StreamDeckBarsNoop"

local function isMac()
  return IsMacClient ~= nil and IsMacClient() == true
end

-- Modifier prefix for a bar (1-5) on this client.
function Bindings.prefix(bar)
  if bar == 5 then return isMac() and Bindings.BAR5_MAC or Bindings.BAR5_OTHER end
  return Bindings.PREFIXES[bar]
end

-- Off macOS the helper may have to turn NumLock on before it sends a keypad key, and
-- WoW binds NumLock to Toggle Autorun by default. Binding NumLock to a button that
-- does nothing keeps that from making the character run.
function Bindings.overridesNumLock()
  return not isMac()
end

-- Returns every binding as { bar, button, key }.
function Bindings.list()
  local out = {}
  for bar = 1, #ns.Layout.BUTTONS do
    for button = 1, ns.Layout.BUTTONS[bar] do
      out[#out + 1] = {
        bar = bar,
        button = button,
        key = Bindings.prefix(bar) .. Bindings.KEYS[button],
      }
    end
  end
  return out
end

local function noopButton()
  if not Bindings.noop then
    Bindings.noop = CreateFrame("Button", Bindings.NOOP_BUTTON)
  end
  return Bindings.noop
end

-- Applies the bindings owned by `owner` through the current layout.
-- Returns false when blocked by combat.
function Bindings.apply(owner)
  if InCombatLockdown() then return false end
  ClearOverrideBindings(owner)
  local layout = ns.Layout.current
  for _, b in ipairs(Bindings.list()) do
    layout.bind(owner, b.key, b.bar, b.button)
  end
  if Bindings.overridesNumLock() then
    noopButton()
    SetOverrideBindingClick(owner, true, "NUMLOCK", Bindings.NOOP_BUTTON)
  end
  return true
end

return Bindings
