-- Chart rows for a view: Kitty pixel images where the terminal supports them, text blocks everywhere else.
local draw = require "ticker.ui.draw"

local M = {}

-- per view: two image ids used in turn, so a new image is on screen before the old one is replaced
local images = {}
local SLOTS = { board = { 1, 2 }, side = { 3, 4 } }

local function signature(o, W, H, color, rule)
  local v = o.v
  local parts = { o.cw, o.H, W, H, color, rule, v.ref or "", v.n }
  for i = 1, v.n do
    parts[#parts + 1] = ("%.10g"):format(v.vals[i])
  end
  return table.concat(parts, ",")
end

-- the same options as draw.chart; `view_id` names the image ("board" or "side")
function M.lines(view_id, o)
  local kitty = require "ticker.kitty"
  if not (o.v and o.v.n > 0 and kitty.enabled()) or o.cw > kitty.MAX_CELLS or o.H > kitty.MAX_CELLS then
    return draw.chart(o)
  end

  local P = draw.palette()
  local hl, push = draw.hl, draw.push
  local v = o.v
  local bot, top = draw.chart_range(v)
  local color = v.vals[v.n] >= (v.ref or v.vals[1]) and P.up or P.down

  -- draw at the terminal's pixel resolution, within a sane cap
  local cw_px, ch_px = kitty.cell_size()
  local scale = math.min(1, 2400 / (o.cw * cw_px), 1200 / (o.H * ch_px))
  local W = math.max(o.cw, math.floor(o.cw * cw_px * scale + 0.5))
  local H = math.max(o.H, math.floor(o.H * ch_px * scale + 0.5))

  local img = images[view_id] or { turn = 1 }
  images[view_id] = img
  local key = signature(o, W, H, color, P.rule)
  if img.key ~= key then
    local rgba = require("ticker.raster").area {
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
      dot = true,
    }
    img.turn = 3 - img.turn
    img.id = kitty.id(SLOTS[view_id][img.turn])
    kitty.transmit(img.id, rgba, W, H, o.cw, o.H)
    img.key = key
  end

  -- the crosshair: a text column from the top down to the line, where the image is empty anyway
  local cap_row
  if o.col then
    local units = o.H * 8
    local level = math.max(1, math.min(units, math.floor((v.vals[o.col] - bot) / (top - bot) * units + 0.5)))
    cap_row = o.H - math.floor((level - 1) / 8)
  end

  local cells, hair, empty = hl(("#%06x"):format(img.id), P.bg), hl(P.faint), hl(nil)
  local lines = {}
  for r = 1, o.H do
    local line = {}
    for i = 1, o.cw do
      if i == o.col and r < cap_row then
        push(line, "│", hair, o.action)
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

-- forget a view's images (it closed)
function M.release(view_id)
  local img = images[view_id]
  if img then
    local kitty = require "ticker.kitty"
    for _, slot in ipairs(SLOTS[view_id]) do
      kitty.delete(kitty.id(slot))
    end
  end
  images[view_id] = nil
end

return M
