-- Charts for the views: Kitty pixel images where the terminal supports them, text everywhere else.
-- The big chart (with its crosshair) and the small day charts on cards and rows.
local draw = require "ticker.ui.draw"

local M = {}

local images = require "ticker.ui.images"
local image, send, id_color, pixels = images.get, images.send, images.color, images.pixels

local function series_key(parts, v)
  parts[#parts + 1] = v.ref or ""
  parts[#parts + 1] = v.n
  for i = 1, v.n do
    parts[#parts + 1] = ("%.10g"):format(v.vals[i])
  end
  return table.concat(parts, ",")
end

-- Forget a view's images (it closed).
M.release = images.release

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

  local alerts = draw.alert_rows(o.alerts, bot, top, o.H, v.vals[v.n])
  local marks = {}
  for r = 1, o.H do
    marks[#marks + 1] = alerts[r] and alerts[r].price
  end
  local key = series_key({ o.cw, o.H, W, H, color, P.rule, P.warn, table.concat(marks, ";") }, v)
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
      marks = marks,
      mark = P.warn,
      lw = lw,
      dot = true,
    }
    img.w, img.h = W, H
    send(img, img.rgba, W, H, o.cw, o.H, key)
  end

  local hair = o.col and crosshair(owner, img, o, bot, top, color, lw)
  local cells = hl(id_color(img), P.bg)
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
    draw.price_label(line, r, o.labels, o.cw, alerts[r], bot, top, o.H)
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

  return images.cells(cols, rows), id_color(img)
end

return M
