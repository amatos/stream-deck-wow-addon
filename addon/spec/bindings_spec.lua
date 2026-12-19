local helpers = require("helpers")
local mock = require("wowmock")

describe("Bindings", function()
  local ns, B, env

  local function load(opts)
    env = mock.install(opts)
    ns = helpers.load({}, "Layout", "Bindings")
    B = ns.Bindings
  end

  before_each(function() load() end)

  after_each(mock.restore)

  local function count()
    local n = 0
    for _ in pairs(env.bindings) do n = n + 1 end
    return n
  end

  for _, mac in ipairs({ true, false }) do
    describe(mac and "on macOS" or "off macOS", function()
      before_each(function() load({ mac = mac }) end)

      it("lists 60 unique keys", function()
        local list = B.list()
        assert.equal(60, #list)
        local seen = {}
        for _, b in ipairs(list) do
          assert.is_nil(seen[b.key], b.key)
          seen[b.key] = true
        end
      end)

      it("matches the spec table for bars 1-4", function()
        local list = B.list()
        assert.same({ bar = 1, button = 1, key = "CTRL-SHIFT-NUMPAD1" }, list[1])
        assert.same({ bar = 1, button = 10, key = "CTRL-SHIFT-NUMPAD0" }, list[10])
        assert.same({ bar = 2, button = 11, key = "CTRL-NUMPADDIVIDE" }, list[23])
        assert.same({ bar = 3, button = 12, key = "SHIFT-NUMPADMULTIPLY" }, list[36])
        assert.same({ bar = 4, button = 1, key = "NUMPAD1" }, list[37])
        assert.same({ bar = 4, button = 12, key = "NUMPADMULTIPLY" }, list[48])
      end)

      it("never uses ALT without CTRL (bare ALT self-casts)", function()
        for _, b in ipairs(B.list()) do
          if b.key:find("ALT") then assert.truthy(b.key:find("^ALT%-CTRL%-"), b.key) end
        end
      end)
    end)
  end

  describe("on macOS", function()
    before_each(function() load({ mac = true }) end)

    it("uses META for bar 5", function()
      local list = B.list()
      assert.same({ bar = 5, button = 1, key = "META-NUMPAD1" }, list[49])
      assert.same({ bar = 5, button = 12, key = "META-NUMPADMULTIPLY" }, list[60])
    end)

    it("leaves NumLock alone", function()
      assert.is_false(B.overridesNumLock())
      assert.is_true(B.apply({}))
      assert.is_nil(env.bindings.NUMLOCK)
      assert.equal(60, count())
    end)
  end)

  describe("off macOS", function()
    it("uses ALT-CTRL for bar 5, in WoW's modifier order", function()
      local list = B.list()
      assert.same({ bar = 5, button = 1, key = "ALT-CTRL-NUMPAD1" }, list[49])
      assert.same({ bar = 5, button = 12, key = "ALT-CTRL-NUMPADMULTIPLY" }, list[60])
    end)

    it("binds NumLock to a button that does nothing", function()
      assert.is_true(B.overridesNumLock())
      assert.is_true(B.apply({}))
      assert.same({ click = "StreamDeckBarsNoop", priority = true }, env.bindings.NUMLOCK)
      assert.equal(61, count())
      local noop = env.frames[#env.frames]
      assert.equal("Button", noop.frameType)
      assert.equal("StreamDeckBarsNoop", noop.name)
      assert.is_nil(next(noop.scripts))
    end)

    it("creates the NumLock button only once", function()
      B.apply({})
      B.apply({})
      assert.equal(1, #env.frames)
    end)
  end)

  it("treats a client without IsMacClient as not macOS", function()
    _G.IsMacClient = nil
    assert.equal("ALT-CTRL-", B.prefix(5))
  end)

  it("binds Blizzard action commands", function()
    ns.Layout.use("blizzard")
    assert.is_true(B.apply({}))
    assert.equal(1, env.cleared)
    assert.same({ command = "ACTIONBUTTON1", priority = true }, env.bindings["CTRL-SHIFT-NUMPAD1"])
    assert.same({ command = "MULTIACTIONBAR1BUTTON12", priority = true }, env.bindings["CTRL-NUMPADMULTIPLY"])
    assert.same({ command = "MULTIACTIONBAR2BUTTON1", priority = true }, env.bindings["SHIFT-NUMPAD1"])
    assert.same({ command = "MULTIACTIONBAR3BUTTON12", priority = true }, env.bindings["NUMPADMULTIPLY"])
    assert.same({ command = "MULTIACTIONBAR4BUTTON1", priority = true }, env.bindings["ALT-CTRL-NUMPAD1"])
  end)

  it("binds Bartender4 buttons by click with the Keybind button", function()
    ns.Layout.use("bartender")
    assert.is_true(B.apply({}))
    assert.same({ click = "BT4Button1", mouseButton = "Keybind", priority = true }, env.bindings["CTRL-SHIFT-NUMPAD1"])
    assert.same({ click = "BT4Button61", mouseButton = "Keybind", priority = true }, env.bindings["CTRL-NUMPAD1"])
    assert.same({ click = "BT4Button60", mouseButton = "Keybind", priority = true }, env.bindings["SHIFT-NUMPADMULTIPLY"])
    assert.same({ click = "BT4Button25", mouseButton = "Keybind", priority = true }, env.bindings["NUMPAD1"])
    assert.same({ click = "BT4Button36", mouseButton = "Keybind", priority = true }, env.bindings["NUMPADMULTIPLY"])
    assert.same({ click = "BT4Button48", mouseButton = "Keybind", priority = true }, env.bindings["ALT-CTRL-NUMPADMULTIPLY"])
  end)

  it("refuses in combat", function()
    env.combat = true
    assert.is_false(B.apply({}))
    assert.equal(0, env.cleared)
    assert.is_nil(next(env.bindings))
  end)
end)
