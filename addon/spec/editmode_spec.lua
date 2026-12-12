local helpers = require("helpers")
local mock = require("wowmock")

describe("EditMode", function()
  local ns, lib, root

  before_each(function()
    mock.install({ physicalHeight = 1440 })
    ns = helpers.load({ LibEditMode = mock.libEditMode() },
      "Encoding", "Layout", "State", "Bindings", "Strip", "Options", "EditMode", "Core")
    ns.Core.onEvent(nil, "PLAYER_LOGIN")
    lib, root = ns.LibEditMode, ns.Strip.root
  end)

  after_each(mock.restore)

  it("registers the strip with a top-left default", function()
    local frame = lib.frames[root]
    assert.equal("Stream Deck Bars strip", frame.name)
    assert.same({ point = "TOPLEFT", x = 0, y = 0 }, frame.default)
  end)

  it("saves a drag as a whole-pixel top-left position", function()
    root.left, root.top = 99.6, 1440 - 40.4
    lib.frames[root].callback(root, "Modern", "CENTER", 12.3, 45.6)
    assert.equal(100, StreamDeckBarsDB.x)
    assert.equal(40, StreamDeckBarsDB.y)
    assert.same({ "TOPLEFT", UIParent, "TOPLEFT", 100, -40 }, root.points[1])
  end)

  it("adds a size slider", function()
    local slider = lib.settings[root][1]
    assert.equal("slider", slider.kind)
    assert.same({ 1, 4, 1 }, { slider.minValue, slider.maxValue, slider.valueStep })
    assert.equal(1, slider.get("Modern"))
    slider.set("Modern", 2)
    assert.equal(2, slider.get("Modern"))
    assert.equal(2 * 768 / 1440, root.scale)
  end)
end)
