-- The big price under the name: JetBrains Mono Light digits drawn as an image two rows tall where the terminal
-- shows Kitty graphics, block digits three rows tall elsewhere.
local draw = require "ticker.ui.draw"
local fmt = require "ticker.format"

local M = {}

-- How many rows the price takes in this terminal. Views ask when they open, since Volt fixes section heights.
function M.rows()
  return require("ticker.kitty").enabled() and 2 or 3
end

-- the separators are narrow in a monospaced font's terms, so they get their ink plus this much space each side
local TIGHT = { ["."] = true, [","] = true }
local SIDE = 70 -- font units

-- Glyph positions for `text` at `em` pixels per em and the unit after it at `small`; returns them and the width.
local function layout(text, unit, em, small, base, color, dim)
  local font = require "ticker.glyphs"
  local glyphs, s = {}, em / font.upm
  local first = font.glyphs[text:sub(1, 1)]
  local x = first and 2 - first.box[1] * s or 0 -- the ink starts flush left, like the name above it
  for ch in text:gmatch "." do
    local g = font.glyphs[ch]
    if g and TIGHT[ch] then
      glyphs[#glyphs + 1] = { ch = ch, x = x + (SIDE - g.box[1]) * s, y = base, em = em, color = color }
      x = x + (g.box[3] - g.box[1] + 2 * SIDE) * s
    elseif g then
      glyphs[#glyphs + 1] = { ch = ch, x = x, y = base, em = em, color = color }
      x = x + g.adv * s
    end
  end
  if unit then
    x = x + small * 0.4
    for ch in unit:gmatch "." do
      glyphs[#glyphs + 1] = { ch = ch, x = x, y = base, em = small, color = dim }
      x = x + font.glyphs[ch].adv * small / font.upm
    end
  end
  return glyphs, x
end

-- The price as an image two rows tall, at most `width` cells wide (the unit goes first when it doesn't fit).
local function image_lines(o, text, color)
  local images = require "ticker.ui.images"
  local font = require "ticker.glyphs"
  local P = draw.palette()
  local cw_px, ch_px = require("ticker.kitty").cell_size()
  local H = 2 * ch_px
  -- the digits as tall as the two rows allow with room for a comma's tail; the unit at the size of the text
  local top, bottom = font.glyphs["0"].box[4], font.glyphs[","].box[2]
  local em = (H - 3) * font.upm / (top - bottom)
  local base = 2 + top * em / font.upm
  local small = ch_px * font.upm / (font.ascender - font.descender)

  for _, unit in ipairs(o.unit and { o.unit, false } or { false }) do
    local glyphs, w = layout(text, unit or nil, em, small, base, color, P.dim)
    local cols = math.ceil((w + 2) / cw_px)
    if cols <= o.width then
      local img = images.get(o.owner, o.owner .. ":price")
      if not img then
        return nil
      end
      local W, Hpx = images.pixels(cols, 2)
      local key = table.concat({ text, tostring(unit), color, P.dim, W, Hpx }, "|")
      if img.key ~= key then
        -- drawn at the pixel size the cells really have (pixels() may scale a huge view down)
        local k = Hpx / H
        for _, g in ipairs(glyphs) do
          g.x, g.y, g.em = g.x * k, g.y * k, g.em * k
        end
        images.send(img, require("ticker.raster").text { w = W, h = Hpx, glyphs = glyphs }, W, Hpx, cols, 2, key)
      end
      local rows, group = images.cells(cols, 2), draw.hl(images.color(img), P.bg)
      return { { { rows[1], group } }, { { rows[2], group } } }
    end
  end
end

---@class ticker.PriceOpts
---@field owner string the view ("board" or "side")
---@field val number? the price; nil while there is none
---@field color string "#rrggbb"
---@field width integer columns available
---@field rows integer rows the view set aside (from M.rows() when it opened)
---@field unit string? the currency, shown small after the number when there is room

-- The price's lines, exactly `rows` of them.
---@param o ticker.PriceOpts
function M.lines(o)
  local P, hl, strw = draw.palette(), draw.hl, draw.strw
  local lines

  if o.rows >= 2 and require("ticker.kitty").enabled() then
    lines = image_lines(o, o.val and fmt.price(o.val) or "--.--", o.color)
  end

  if not lines then
    local digits = draw.big(o.val and fmt.plain(o.val) or "--.--")
    local g = hl(o.color)
    if o.rows >= 3 and strw(digits[1]) <= o.width then
      lines = { { { digits[1], g } }, { { digits[2], g } }, { { digits[3], g } } }
      if o.unit and strw(digits[3]) + 2 + strw(o.unit) <= o.width then
        lines[3][2] = { "  " .. o.unit, hl(P.dim) }
      end
    else
      -- no room for large digits: bold text
      lines = { { { o.val and fmt.price(o.val) or "—", hl(o.color, nil, true) } } }
    end
  end

  for i = #lines + 1, o.rows do
    lines[i] = {}
  end
  return lines
end

return M
