local helpers = require("helpers")
local mock = require("wowmock")

describe("Options", function()
  local ns, env, s

  before_each(function()
    env = mock.install()
    ns = helpers.load({ LibEditMode = mock.libEditMode() },
      "Encoding", "Layout", "State", "Bindings", "Strip", "Options", "EditMode", "Core")
    ns.Core.onEvent(nil, "PLAYER_LOGIN")
    s = env.settings
  end)

  after_each(mock.restore)

  it("registers an AddOns category", function()
    assert.equal(s.category, s.registered)
    assert.equal("Stream Deck Bars", s.category.name)
  end)

  it("stores settings in the saved variables", function()
    for key, varType in pairs({ shown = "boolean", size = "number", layout = "string" }) do
      assert.equal(StreamDeckBarsDB, s.settings[key].tbl)
      assert.equal(varType, s.settings[key].varType)
    end
  end)

  it("shows and hides the strip", function()
    assert.equal("checkbox", s.controls.shown.kind)
    s.settings.shown:SetValue(false)
    assert.is_false(ns.Strip.root.shown)
    s.settings.shown:SetValue(true)
    assert.is_true(ns.Strip.root.shown)
  end)

  it("sizes the strip from 1x to 4x", function()
    local options = s.controls.size.options
    assert.same({ 1, 4, 1 }, { options.min, options.max, options.step })
    assert.equal("2x", options.format(2))
    s.settings.size:SetValue(3)
    assert.equal(3 * 768 / 1440, ns.Strip.root.scale)
  end)

  it("switches the bar layout and rebinds", function()
    local values = {}
    for _, o in ipairs(s.controls.layout.options()) do values[#values + 1] = o.value end
    assert.same({ "auto", "blizzard", "bartender" }, values)
    _G.Bartender4 = {}
    mock.button("BT4Button1", 1)
    s.settings.layout:SetValue("bartender")
    assert.equal("bartender", ns.Layout.current.name)
    assert.equal("BT4Button1", env.bindings["CTRL-SHIFT-NUMPAD1"].click)
  end)

  it("has a button that reapplies keybinds", function()
    local button = s.initializers[1]
    assert.equal("Reapply", button.text)
    local cleared = env.cleared
    button.onClick()
    assert.equal(cleared + 1, env.cleared)
  end)
end)
