-- Draws the data grid and count area (docs/strip-format.md §2, §7).
local _, ns = ...

local Strip = {}
ns.Strip = Strip

local E -- ns.Encoding, resolved in create()

Strip.MAX_SIZE = 4 -- largest size multiplier
Strip.size = 1     -- physical pixels per strip pixel

-- Scale that makes 1 UI unit equal 1 physical pixel.
function Strip.pixelScale()
  local _, height = GetPhysicalScreenSize()
  if not height or height <= 0 then return 1 end
  return 768 / height
end

local function newBlock(root, x, y, size)
  local t = root:CreateTexture(nil, "ARTWORK")
  t:SetSize(size, size)
  t:SetPoint("TOPLEFT", root, "TOPLEFT", x, -y)
  t:SetColorTexture(0, 0, 0, 1)
  return t
end

local function newText(root, x, y)
  local fs = root:CreateFontString(nil, "OVERLAY")
  fs:SetFont(E.COUNT_FONT, E.COUNT_FONT_SIZE, "MONOCHROME")
  fs:SetTextColor(1, 1, 1, 1)
  fs:SetJustifyH("LEFT")
  fs:SetPoint("TOPLEFT", root, "TOPLEFT", x, -y)
  return fs
end

-- Creates the strip frame. settings = { x = px, y = px, size = n }: x and y in physical
-- pixels from the window's top-left, n the size multiplier.
function Strip.create(settings)
  E = ns.Encoding
  local root = CreateFrame("Frame", "StreamDeckBarsStrip", UIParent)
  root:SetIgnoreParentScale(true)
  root:SetFrameStrata("TOOLTIP")
  root:SetFrameLevel(10000)
  root:SetClampedToScreen(true)

  -- Everything sits inside a black padding border (docs/strip-format.md §2).
  local pad = E.PADDING
  local gridW = E.gridSize()
  local areaX, areaY = E.countAreaOffset()
  areaX, areaY = areaX + pad, areaY + pad

  local bg = root:CreateTexture(nil, "BACKGROUND")
  bg:SetColorTexture(0, 0, 0, 1)
  bg:SetAllPoints(root)

  local blocks = {}
  for i = 1, E.SYMBOL_COUNT do
    local x, y = E.blockPosition(i)
    blocks[i] = newBlock(root, pad + x, pad + y, E.BLOCK)
  end

  local reference = newText(root, areaX, areaY)
  reference:SetText(E.COUNT_REFERENCE)

  Strip.root = root
  Strip.bg = bg
  Strip.blocks = blocks
  Strip.reference = reference
  Strip.cells = {}
  Strip.areaX, Strip.areaY = areaX, areaY
  Strip.width = 2 * pad + math.max(gridW, E.COUNT_AREA_WIDTH)
  Strip.countCells = 0

  Strip.size = settings and settings.size or 1
  Strip.applyScale()
  Strip.setPosition(settings)
  Strip.setCountLines(0)
  return root
end

-- Each strip pixel covers `size` x `size` physical pixels.
function Strip.applyScale()
  Strip.root:SetScale(Strip.pixelScale() * Strip.size)
end

-- Sets the size multiplier and keeps the top-left corner at the same physical pixel.
function Strip.setSize(size, position)
  Strip.size = size
  Strip.applyScale()
  Strip.setPosition(position)
end

-- position = { x = px, y = px } in physical pixels from the window's top-left.
function Strip.setPosition(position)
  local x, y = 0, 0
  if position then x, y = position.x or 0, position.y or 0 end
  Strip.root:ClearAllPoints()
  Strip.root:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / Strip.size, -y / Strip.size)
  Strip.setCountLines(Strip.countCells or 0)
end

-- The strip's current top-left, for example after a drag, in physical pixels from the
-- window's top-left, rounded to whole pixels so blocks stay pixel-exact.
function Strip.pixelPosition()
  local _, height = GetPhysicalScreenSize()
  local size = Strip.size
  return {
    x = math.floor(Strip.root:GetLeft() * size + 0.5),
    y = math.floor(height - Strip.root:GetTop() * size + 0.5),
  }
end

-- Sizes the strip for the reference line plus `cells` count cells.
function Strip.setCountLines(cells)
  Strip.countCells = cells
  local lines = 1 + math.ceil(cells / E.COUNT_CELLS_PER_LINE)
  Strip.root:SetSize(Strip.width, Strip.areaY + lines * E.COUNT_LINE_HEIGHT + E.PADDING)
end

local function cell(k)
  local fs = Strip.cells[k]
  if not fs then
    local x, y = E.countCellPosition(k)
    fs = newText(Strip.root, Strip.areaX + x, Strip.areaY + y)
    Strip.cells[k] = fs
  end
  return fs
end

-- Paints symbols (array of SYMBOL_COUNT) and count values (array, values may be secret).
function Strip.render(symbols, counts)
  for i, s in ipairs(symbols) do
    local r, g, b = E.symbolToColor(s)
    Strip.blocks[i]:SetColorTexture(r, g, b, 1)
  end
  local n = #counts
  for k = 1, n do
    local fs = cell(k)
    -- SetText accepts secret values; never compare or format them here.
    fs:SetText(counts[k])
    fs:Show()
  end
  for k = n + 1, #Strip.cells do
    Strip.cells[k]:SetText("")
    Strip.cells[k]:Hide()
  end
  Strip.setCountLines(n)
end

function Strip.setShown(shown)
  if shown then Strip.root:Show() else Strip.root:Hide() end
end

return Strip
