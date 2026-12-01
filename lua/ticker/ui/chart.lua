-- Charts for the views: Kitty pixel images where the terminal supports them, text everywhere else.
-- The big chart (with its crosshair) and the small day charts on cards and rows.
local draw = require "ticker.ui.draw"

local M = {}

---------------------------------------------------------------- images

-- Images by name ("board", "board:hair", "board:mini:SPY", …), each owned by a view. An image has two ids
-- used in turn, so a new picture is on screen before the old one is replaced.
local images = {}
local next_slot = 1

local function image(owner, name)
  local img = images[name]
  if not img then
    if next_slot + 1 >= 4096 then
      return nil -- out of ids for this Neovim; callers fall back to text
    end
    img = { owner = owner, slots = { next_slot, next_slot + 1 }, turn = 1 }
    next_slot = next_slot + 2
    images[name] = img
  end
  return img
end

local function send(img, rgba, w, h, cols, rows, key)
  local kitty = require "ticker.kitty"
  img.turn = 3 - img.turn
  img.id = kitty.id(img.slots[img.turn])
  kitty.transmit(img.id, rgba, w, h, cols, rows)
  img.key = key
end

-- the colour that carries an image's id in its placeholder cells
local function id_color(img)
  return ("#%06x"):format(img.id)
end

-- pixel size of cols×rows cells, at the terminal's resolution within a sane cap
local function pixels(cols, rows)
  local cw_px, ch_px = require("ticker.kitty").cell_size()
  local scale = math.min(1, 2400 / (cols * cw_px), 1200 / (rows * ch_px))
  return math.max(cols, math.floor(cols * cw_px * scale + 0.5)), math.max(rows, math.floor(rows * ch_px * scale + 0.5))
end

local function series_key(parts, v)
  parts[#parts + 1] = v.ref or ""
  parts[#parts + 1] = v.n
  for i = 1, v.n do
    parts[#parts + 1] = ("%.10g"):format(v.vals[i])
  end
  return table.concat(parts, ",")
end

-- Forget a view's images (it closed). Their ids are kept for when it opens again.
function M.release(owner)
  local kitty = require "ticker.kitty"
  for _, img in pairs(images) do
    if img.owner == owner then
      for _, slot in ipairs(img.slots) do
        kitty.delete(kitty.id(slot))
      end
      img.key, img.id, img.rgba = nil, nil, nil
    end
  end
end

---------------------------------------------------------------- the big chart

-- The crosshair: a few columns of the chart drawn again with a dotted line and a dot, as their own image.
-- Moving the crosshair re-sends only this strip.
local function crosshair(owner, img, o, bot, top, color, lw)
  local P = draw.palette()
  local strip = image(owner, owner .. ":hair")
  if not strip then
    return nil
  end
  local cell = img.w / o.cw
  local r = lw * 2.2
  local reach = r + math.max(1.5, lw * 0.9) + 1 -- the dot and its ring
  local side = math.max(1, math.ceil(reach / cell - 0.5))
  local c0, c1 = math.max(1, o.col - side), math.min(o.cw, o.col + side)
  if not require("ticker.kitty").cell_source then
    -- Kitty fits each image into its cells keeping its proportions. With a guessed cell size the proportions are
    -- off, so a narrow strip would be fitted differently from the chart and leave slivers at its sides; the whole
    -- chart is sent instead, fitted the same way as the chart under it.
    c0, c1 = 1, o.cw
  end
  local key = table.concat({ img.key, o.col, c0, c1, P.dim, P.bg }, "|")
  if strip.key ~= key then
    local x0, x1 = math.floor((c0 - 1) * cell + 0.5), math.floor(c1 * cell + 0.5)
    local rgba = require("ticker.raster").crosshair {
      src = img.rgba,
      w = img.w,
      h = img.h,
      x0 = x0,
      x1 = x1,
      x = (o.col - 0.5) * cell,
      y = (top - o.v.vals[o.col]) * img.h / (top - bot),
      color = color,
      hair = P.dim,
      bg = P.bg,
      lw = lw,
      r = r,
    }
    send(strip, rgba, x1 - x0, img.h, c1 - c0 + 1, o.H, key)
  end
  return { img = strip, c0 = c0, c1 = c1 }
end

-- The chart rows: the same options as draw.chart; `owner` names the view ("board" or "side").
function M.lines(owner, o)
  local kitty = require "ticker.kitty"
  if not (o.v and o.v.n > 0 and kitty.enabled()) or o.cw > kitty.MAX_CELLS or o.H > kitty.MAX_CELLS then
    return draw.chart(o)
  end
  local img = image(owner, owner)
  if not img then
    return draw.chart(o)
  end

  local P = draw.palette()
  local hl, push = draw.hl, draw.push
  local v = o.v
  local bot, top = draw.chart_range(v)
  local color = v.vals[v.n] >= (v.ref or v.vals[1]) and P.up or P.down
  local W, H = pixels(o.cw, o.H)
  local lw = math.max(1.6, H / 110)

  local key = series_key({ o.cw, o.H, W, H, color, P.rule }, v)
  if img.key ~= key then
    img.rgba = require("ticker.raster").area {
      vals = v.vals,
      n = v.n,
      cols = o.cw,
      ref = v.ref,
      bot = bot,
      top = top,
      w = W,
      h = H,
      color = color,
      rule = draw.mix(P.faint, P.bg, 20),
      lw = lw,
      dot = true,
    }
    img.w, img.h = W, H
    send(img, img.rgba, W, H, o.cw, o.H, key)
  end

  local hair = o.col and crosshair(owner, img, o, bot, top, color, lw)
  local cells, empty = hl(id_color(img), P.bg), hl(nil)
  local hair_cells = hair and hl(id_color(hair.img), P.bg)
  local lines = {}
  for r = 1, o.H do
    local line = {}
    for i = 1, o.cw do
      if hair and i >= hair.c0 and i <= hair.c1 then
        push(line, kitty.cell(r - 1, i - hair.c0), hair_cells, o.action)
      else
        push(line, kitty.cell(r - 1, i - 1), cells, o.action)
      end
    end
    if o.labels and (r == 1 or r == o.H or r == math.ceil(o.H / 2)) then
      local x = bot + (top - bot) * ((o.H - r) + 0.5) / o.H
      local label = o.labels.fmt(x)
      push(line, string.rep(" ", o.labels.w - o.cw - draw.strw(label)), empty)
      push(line, label, hl(P.dim))
    end
    lines[r] = line
  end
  return lines
end

---------------------------------------------------------------- small day charts

-- A small pixel chart of `sym`'s day, `cols`×`rows` cells: green above the reference line (the previous close,
-- or 24 hours ago), red below, with a dotted line at the reference. Returns one string of placeholder cells per
-- row and the colour to draw them in, or nil where text should be used instead (no Kitty, no data yet).
function M.mini(owner, sym, cols, rows, dot)
  local kitty = require "ticker.kitty"
  if cols < 2 or not kitty.enabled() then
    return nil
  end
  local store = require "ticker.store"
  local points = math.max(16, cols * 8)
  local v = store.view(sym, 1, points) -- the 1D period: the day, or the past 24 hours
  if not (v and v.n >= 2) then
    return nil
  end
  local img = image(owner, owner .. ":mini:" .. sym)
  if not img then
    return nil
  end

  local P = draw.palette()
  local W, H = pixels(cols, rows)
  local key = series_key({ cols, rows, W, H, P.up, P.down, P.faint, dot and 1 or 0 }, v)
  if img.key ~= key then
    local ref = v.ref or v.vals[1]
    local lo, hi = ref, ref
    for i = 1, v.n do
      lo, hi = math.min(lo, v.vals[i]), math.max(hi, v.vals[i])
    end
    local span = hi - lo > 0 and hi - lo or math.abs(hi) * 0.01 + 1e-9
    local lw = math.max(1.6, H / rows / 14) -- the same stroke on cards and rows
    local rgba = require("ticker.raster").area {
      vals = v.vals,
      n = v.n,
      cols = points,
      ref = ref,
      bot = lo - span * 0.12,
      top = hi + span * 0.12,
      w = W,
      h = H,
      color = P.up,
      down = P.down,
      split = true,
      rule = P.faint,
      lw = lw,
      dash = math.max(2, math.floor(lw * 1.4 + 0.5)),
      dot = dot,
    }
    send(img, rgba, W, H, cols, rows, key)
  end

  local out = {}
  for r = 1, rows do
    local cells = {}
    for c = 1, cols do
      cells[c] = kitty.cell(r - 1, c - 1)
    end
    out[r] = table.concat(cells)
  end
  return out, id_color(img)
end

return M
