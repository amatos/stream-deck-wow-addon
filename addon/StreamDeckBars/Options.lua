-- The addon's page in Options > AddOns, built with Blizzard's Settings API.
local _, ns = ...

local Options = {}
ns.Options = Options

local LAYOUTS = {
  { "auto", "Automatic" },
  { "blizzard", "Blizzard action bars" },
  { "bartender", "Bartender4" },
}

local function layoutOptions()
  local container = Settings.CreateControlTextContainer()
  for _, layout in ipairs(LAYOUTS) do container:Add(layout[1], layout[2]) end
  return container:GetData()
end

-- Registers the settings page. Call once, after saved variables have loaded.
function Options.register()
  local Core, db = ns.Core, ns.Core.db()
  local category, layout = Settings.RegisterVerticalLayoutCategory("Stream Deck Bars")

  local shown = Settings.RegisterAddOnSetting(category, "StreamDeckBars_Shown", "shown", db,
    Settings.VarType.Boolean, "Show strip", true)
  shown:SetValueChangedCallback(function(_, value) Core.setShown(value) end)
  Settings.CreateCheckbox(category, shown,
    "Draws the data strip the helper app reads. The Stream Deck stops updating while it is hidden.")

  local size = Settings.RegisterAddOnSetting(category, "StreamDeckBars_Size", "size", db,
    Settings.VarType.Number, "Strip size", 1)
  size:SetValueChangedCallback(function(_, value) Core.setSize(value) end)
  local sizeOptions = Settings.CreateSliderOptions(1, ns.Strip.MAX_SIZE, 1)
  sizeOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right,
    function(value) return string.format("%dx", value) end)
  Settings.CreateSlider(category, size, sizeOptions,
    "Draws each strip pixel as a square of this many screen pixels. Use 2 or more when macOS "
      .. "scales the display (HiDPI), so the helper can still read the strip.")

  local bars = Settings.RegisterAddOnSetting(category, "StreamDeckBars_Layout", "layout", db,
    Settings.VarType.String, "Action bars", "auto")
  bars:SetValueChangedCallback(function(_, value) Core.setLayout(value) end)
  Settings.CreateDropdown(category, bars, layoutOptions,
    "Which action bars to mirror. Automatic uses Bartender4 when it is loaded.")

  layout:AddInitializer(CreateSettingsButtonInitializer("Keybinds", "Reapply",
    function() Core.applyBindings() end,
    "Sets the Stream Deck keybinds again. In combat, they are applied when combat ends.", true))

  Settings.RegisterAddOnCategory(category)
  Options.category = category
end

function Options.open()
  Settings.OpenToCategory(Options.category:GetID())
end

return Options
