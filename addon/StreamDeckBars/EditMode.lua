-- Lets Blizzard's Edit Mode move and size the strip, through LibEditMode.
local _, ns = ...

local EditMode = {}
ns.EditMode = EditMode

EditMode.NAME = "Stream Deck Bars strip"

-- LibEditMode calls this after a drag or a position reset. Its own anchor can be
-- fractional, so re-anchor at the nearest whole physical pixel.
function EditMode.onMoved()
  ns.Core.setPosition(ns.Strip.pixelPosition())
end

-- Registers the strip with Edit Mode. Call once, after the strip exists.
function EditMode.register()
  local lib, Core = ns.LibEditMode, ns.Core
  local root = ns.Strip.root
  lib:AddFrame(root, EditMode.onMoved, { point = "TOPLEFT", x = 0, y = 0 }, EditMode.NAME)
  lib:AddFrameSettings(root, {
    {
      kind = lib.SettingType.Slider,
      name = "Size",
      desc = "Screen pixels per strip pixel. Use 2 or more on a scaled (HiDPI) display.",
      default = 1,
      minValue = 1,
      maxValue = ns.Strip.MAX_SIZE,
      valueStep = 1,
      get = function() return Core.db().size end,
      set = function(_, value) Core.setSize(value) end,
    },
  })
end

return EditMode
