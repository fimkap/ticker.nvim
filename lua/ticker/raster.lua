-- Pixels for the Kitty renderer: anti-aliased charts, rasterised in Lua into RGBA buffers.
-- The curve is a monotone cubic through the points, so it is smooth but never overshoots a high or low.
local ffi = require "ffi"

local M = {}

function M.rgb(hex)
  return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

local function rgb3(hex)
  return { M.rgb(hex) }
end

-- Fritsch–Carlson tangents for points one unit apart.
local function tangents(y, n)
  local d, m = {}, {}
  for i = 1, n - 1 do
    d[i] = y[i + 1] - y[i]
  end
  m[1], m[n] = d[1] or 0, d[n - 1] or 0
  for i = 2, n - 1 do
    m[i] = d[i - 1] * d[i] <= 0 and 0 or (d[i - 1] + d[i]) / 2
  end
  for i = 1, n - 1 do
    if d[i] == 0 then
      m[i], m[i + 1] = 0, 0
    else
      local a, b = m[i] / d[i], m[i + 1] / d[i]
      local s = a * a + b * b
      if s > 9 then
        local t = 3 / math.sqrt(s)
        m[i], m[i + 1] = t * a * d[i], t * b * d[i]
      end
    end
  end
  return m
end

local function clamp(x, lo, hi)
  return x < lo and lo or x > hi and hi or x
end

-- distance from point (px, py) to the segment (ax, ay)–(bx, by)
local function seg_dist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  local t = len2 > 0 and clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0, 1) or 0
  local cx, cy = ax + t * dx - px, ay + t * dy - py
  return math.sqrt(cx * cx + cy * cy)
end

-- Paint colour c ({r, g, b}) at opacity a over pixel i of buf (straight alpha).
local function over(buf, i, c, a)
  if a <= 0 then
    return
  end
  local da = buf[i + 3] / 255
  local keep = da * (1 - a)
  local oa = a + keep
  buf[i] = math.floor((c[1] * a + buf[i] * keep) / oa + 0.5)
  buf[i + 1] = math.floor((c[2] * a + buf[i + 1] * keep) / oa + 0.5)
  buf[i + 2] = math.floor((c[3] * a + buf[i + 2] * keep) / oa + 0.5)
  buf[i + 3] = math.floor(oa * 255 + 0.5)
end

-- An anti-aliased disc of radius r at (cx, cy) on a w×h buffer.
local function disc(buf, w, h, cx, cy, r, c, alpha)
  for py = math.max(0, math.floor(cy - r - 1)), math.min(h - 1, math.ceil(cy + r + 1)) do
    for px = math.max(0, math.floor(cx - r - 1)), math.min(w - 1, math.ceil(cx + r + 1)) do
      local d = math.sqrt((px + 0.5 - cx) ^ 2 + (py + 0.5 - cy) ^ 2)
      over(buf, (py * w + px) * 4, c, clamp(r + 0.5 - d, 0, 1) * (alpha or 1))
    end
  end
end

---@class ticker.AreaOpts
---@field vals number[] values, one per chart column
---@field n integer how many columns have data (a session in progress fills only part of the chart)
---@field cols integer chart width in columns (cells for a full chart; any count for a small one)
---@field ref number? the reference value, drawn as a dotted line
---@field bot number value at the bottom edge
---@field top number value at the top edge
---@field w integer image width in pixels
---@field h integer image height in pixels
---@field color string "#rrggbb" of the line and fill (above the reference line, with `split`)
---@field down string? with `split`: "#rrggbb" below the reference line
---@field split boolean? colour the line by its side of the reference line and fill towards it (small charts),
---                      instead of one colour filled down to the bottom
---@field rule string "#rrggbb" of the dotted reference line
---@field lw number? stroke width in pixels
---@field dash integer? length of the reference line's dashes in pixels
---@field dot boolean? mark the last point (the live price)
---@field marks number[]? values to draw a dashed line at, over the fill (price alerts)
---@field mark string? "#rrggbb" of those lines

-- Returns the image as an RGBA string (straight alpha, rows top to bottom).
---@param o ticker.AreaOpts
function M.area(o)
  local W, H, n = o.w, o.h, o.n
  local buf = ffi.new("uint8_t[?]", W * H * 4)
  local cell = W / o.cols
  local lw = o.lw or math.max(1.6, H / 110) -- stroke width
  local scale = H / (o.top - o.bot)
  local ref_y = o.ref and (o.top - o.ref) * scale
  local split = o.split and ref_y
  local up = rgb3(o.color)
  local down = split and rgb3(o.down or o.color) or up
  local function color_at(y)
    return split and y > ref_y and down or up
  end

  local ys = {}
  for i = 1, n do
    ys[i] = (o.top - o.vals[i]) * scale
  end
  local m = tangents(ys, n)

  -- point i sits at the centre of chart column i
  local function y_at(x)
    local u = x / cell + 0.5
    if u <= 1 or n == 1 then
      return ys[1]
    elseif u >= n then
      return ys[n]
    end
    local i = math.floor(u)
    local t = u - i
    local t2, t3 = t * t, t * t * t
    return (2 * t3 - 3 * t2 + 1) * ys[i]
      + (t3 - 2 * t2 + t) * m[i]
      + (-2 * t3 + 3 * t2) * ys[i + 1]
      + (t3 - t2) * m[i + 1]
  end

  -- a full chart runs edge to edge; a session in progress stops at its last point
  local x_end = n >= o.cols and W or math.min(W, (n - 0.5) * cell)
  local last_px = math.max(0, math.ceil(x_end) - 1)

  -- the curve at every pixel edge
  local Y = {}
  local y_lo, y_hi = math.huge, -math.huge
  for x = 0, last_px + 1 do
    Y[x] = y_at(math.min(x, x_end))
    y_lo, y_hi = math.min(y_lo, Y[x]), math.max(y_hi, Y[x])
  end

  if split then
    -- the fill: between the curve and the reference line, strongest where the price is furthest from it
    local reach_up, reach_down = math.max(1, ref_y - y_lo), math.max(1, y_hi - ref_y)
    for px = 0, last_px do
      local width = clamp(math.min(px + 1, x_end) - px, 0, 1)
      local yc = (Y[px] + Y[px + 1]) / 2
      local a0, a1 = math.min(yc, ref_y), math.max(yc, ref_y)
      for py = math.max(0, math.floor(a0)), math.min(H - 1, math.ceil(a1) - 1) do
        local cov = clamp(py + 1 - a0, 0, 1) * clamp(a1 - py, 0, 1) * width
        local mid = py + 0.5
        local above = mid < ref_y
        local reach = above and (ref_y - mid) / reach_up or (mid - ref_y) / reach_down
        over(buf, (py * W + px) * 4, above and up or down, (0.04 + 0.26 * reach) * cov)
      end
    end
  else
    -- the fill: fades from the top of the chart to the bottom, with an anti-aliased top edge
    for px = 0, last_px do
      local width = clamp(math.min(px + 1, x_end) - px, 0, 1) -- partial last column
      local yc = (Y[px] + Y[px + 1]) / 2
      for py = math.max(0, math.floor(yc)), H - 1 do
        local cov = clamp(py + 1 - yc, 0, 1) * width
        if cov > 0 then
          over(buf, (py * W + px) * 4, up, (0.05 + 0.4 * (1 - (py + 0.5) / H)) * cov)
        end
      end
    end
  end

  -- the reference line, dotted: over a small chart's fill, else only where the fill isn't
  if ref_y then
    local rule = rgb3(o.rule)
    local py = math.floor(ref_y)
    if py >= 0 and py < H then
      local dash = o.dash or math.max(2, math.floor(cell / 5 + 0.5))
      for px = 0, W - 1 do
        local i = (py * W + px) * 4
        if math.floor(px / dash) % 2 == 0 and (split or buf[i + 3] < 8) then
          over(buf, i, rule, 0.8)
        end
      end
    end
  end

  -- the alerts: longer dashes than the reference line's, over the fill as well
  for _, x in ipairs(o.marks or {}) do
    local y = (o.top - x) * scale
    if y > 0 and y < H then
      local mark = rgb3(o.mark)
      local dash = math.max(3, math.floor(cell / 2 + 0.5))
      local thick = math.max(1, math.floor(lw * 0.6 + 0.5))
      local y0 = clamp(math.floor(y - thick / 2 + 0.5), 0, H - thick)
      for py = y0, y0 + thick - 1 do
        for px = 0, W - 1 do
          if math.floor(px / dash) % 2 == 0 then
            over(buf, (py * W + px) * 4, mark, 0.75)
          end
        end
      end
    end
  end

  -- the line: coverage from the distance to the curve's segments, so slopes stay as thick as flats
  local half = lw / 2
  for px = 0, last_px do
    local k0, k1 = math.max(0, px - 2), math.min(last_px, px + 2)
    local lo, hi = math.huge, -math.huge
    for k = k0, k1 + 1 do
      lo, hi = math.min(lo, Y[k]), math.max(hi, Y[k])
    end
    for py = math.max(0, math.floor(lo - half - 1)), math.min(H - 1, math.ceil(hi + half + 1)) do
      local d = math.huge
      for k = k0, k1 do
        d = math.min(d, seg_dist(px + 0.5, py + 0.5, k, Y[k], k + 1, Y[k + 1]))
      end
      local a = clamp(half + 0.5 - d, 0, 1)
      if a > 0 then
        over(buf, (py * W + px) * 4, color_at(py + 0.5), a)
      end
    end
  end

  -- the live price: a dot at the end of the line
  if o.dot then
    local cx, cy = x_end - (n >= o.cols and cell / 2 or 0), ys[n]
    disc(buf, W, H, cx, cy, lw * 1.9, color_at(cy))
  end

  return ffi.string(buf, W * H * 4)
end

---@class ticker.CrosshairOpts
---@field src string the chart's RGBA, from area()
---@field w integer the chart's width in pixels
---@field h integer the chart's height in pixels
---@field x0 integer the strip's first pixel column
---@field x1 integer the pixel column after the strip
---@field x number the crosshair's position, in chart pixels
---@field y number the point on the line there
---@field color string "#rrggbb" of the dot
---@field hair string "#rrggbb" of the dotted line
---@field bg string "#rrggbb" of the ring around the dot (the background, so the dot stands clear of the line)
---@field lw number the chart's stroke width
---@field r number? the dot's radius

-- A vertical strip of the chart with the crosshair drawn on it: a dotted line through the whole height and a
-- bold dot on the curve. Only the strip changes as the crosshair moves, so it is all that needs sending.
---@param o ticker.CrosshairOpts
function M.crosshair(o)
  local SW, H = o.x1 - o.x0, o.h
  local buf = ffi.new("uint8_t[?]", SW * H * 4)
  local src = ffi.cast("const uint8_t *", o.src)
  for y = 0, H - 1 do
    ffi.copy(buf + y * SW * 4, src + (y * o.w + o.x0) * 4, SW * 4)
  end

  -- the dotted line, anti-aliased across its width
  local x, lw = o.x - o.x0, o.lw
  local half = math.max(0.5, lw * 0.25)
  local dash = math.max(2, math.floor(lw * 0.9 + 0.5))
  local hair = rgb3(o.hair)
  for px = math.max(0, math.floor(x - half - 1)), math.min(SW - 1, math.ceil(x + half + 1)) do
    local cov = clamp(math.min(px + 1, x + half) - math.max(px, x - half), 0, 1)
    if cov > 0 then
      for py = 0, H - 1 do
        if math.floor(py / dash) % 2 == 0 then
          over(buf, (py * SW + px) * 4, hair, 0.9 * cov)
        end
      end
    end
  end

  -- the dot, ringed in the background colour
  local r = o.r or lw * 2.2
  disc(buf, SW, H, x, o.y, r + math.max(1.5, lw * 0.9), rgb3(o.bg))
  disc(buf, SW, H, x, o.y, r, rgb3(o.color))

  return ffi.string(buf, SW * H * 4)
end

---------------------------------------------------------------- text

-- Filling outlines by signed-area accumulation (the method of font-rs): every edge adds the area it covers to the
-- pixels it crosses, and a running sum along each row turns that into coverage. Anti-aliasing is exact, and holes
-- (the inside of a 0 or an 8) come out by themselves because their edges run the other way.
local function edge(acc, W, h, x0, y0, x1, y1)
  if y0 == y1 then
    return
  end
  local dir = 1
  if y0 > y1 then
    dir, x0, y0, x1, y1 = -1, x1, y1, x0, y0
  end
  local dxdy = (x1 - x0) / (y1 - y0)
  local x = x0
  if y0 < 0 then
    x = x - y0 * dxdy
  end
  for y = math.max(0, math.floor(y0)), math.min(h, math.ceil(y1)) - 1 do
    local row = y * W
    local dy = math.min(y + 1, y1) - math.max(y, y0)
    local xnext = x + dxdy * dy
    local d = dy * dir
    local xa, xb = x, xnext
    if xa > xb then
      xa, xb = xb, xa
    end
    local fl, ce = math.floor(xa), math.ceil(xb)
    if ce <= fl + 1 then
      local xmf = 0.5 * (x + xnext) - fl
      acc[row + fl] = acc[row + fl] + d - d * xmf
      acc[row + fl + 1] = acc[row + fl + 1] + d * xmf
    else
      local s = 1 / (xb - xa)
      local x0f = xa - fl
      local a0 = 0.5 * s * (1 - x0f) * (1 - x0f)
      local x1f = xb - ce + 1
      local am = 0.5 * s * x1f * x1f
      acc[row + fl] = acc[row + fl] + d * a0
      if ce == fl + 2 then
        acc[row + fl + 1] = acc[row + fl + 1] + d * (1 - a0 - am)
      else
        local a1 = s * (1.5 - x0f)
        acc[row + fl + 1] = acc[row + fl + 1] + d * (a1 - a0)
        for xi = fl + 2, ce - 2 do
          acc[row + xi] = acc[row + xi] + d * s
        end
        local a2 = a1 + (ce - fl - 3) * s
        acc[row + ce - 1] = acc[row + ce - 1] + d * (1 - a2 - am)
      end
      acc[row + ce] = acc[row + ce] + d * am
    end
    x = xnext
  end
end

-- a quadratic curve as enough straight edges that the error stays well under a pixel
local function curve(acc, W, h, x0, y0, cx, cy, x1, y1)
  local dx, dy = x0 - 2 * cx + x1, y0 - 2 * cy + y1
  local dd = dx * dx + dy * dy
  if dd < 0.333 then
    return edge(acc, W, h, x0, y0, x1, y1)
  end
  local n = 1 + math.floor(math.sqrt(math.sqrt(3 * dd)))
  local px, py = x0, y0
  for i = 1, n - 1 do
    local t = i / n
    local ax, ay = x0 + (cx - x0) * t, y0 + (cy - y0) * t
    local bx, by = cx + (x1 - cx) * t, cy + (y1 - cy) * t
    local qx, qy = ax + (bx - ax) * t, ay + (by - ay) * t
    edge(acc, W, h, px, py, qx, qy)
    px, py = qx, qy
  end
  edge(acc, W, h, px, py, x1, y1)
end

local parsed = {} -- glyph path string -> list of commands
local function commands(path)
  local cmds = parsed[path]
  if not cmds then
    cmds = {}
    local cur
    for tok in path:gmatch "%S+" do
      if tok:match "^%a$" then
        cur = { tok }
        cmds[#cmds + 1] = cur
      else
        cur[#cur + 1] = tonumber(tok)
      end
    end
    parsed[path] = cmds
  end
  return cmds
end

local masks = {}

-- The coverage of glyph `ch` at `em` pixels per em: { cov (floats, w×h), w, h, left, top }, where (left, top) is
-- the mask's corner relative to the glyph's origin on the baseline (y down). Cached per glyph and size.
function M.glyph(ch, em)
  local key = ch .. "|" .. em
  if masks[key] then
    return masks[key]
  end
  local font = require "ticker.glyphs"
  local g = font.glyphs[ch]
  if not g then
    return nil
  end
  local s = em / font.upm
  local left, top = math.floor(g.box[1] * s) - 1, math.floor(-g.box[4] * s) - 1
  local w, h = math.ceil(g.box[3] * s) + 2 - left, math.ceil(-g.box[2] * s) + 2 - top
  local W = w + 2
  local acc = ffi.new("float[?]", W * h)
  local function X(v)
    return v * s - left
  end
  local function Y(v)
    return -v * s - top
  end
  local sx, sy, px, py
  for _, c in ipairs(commands(g.path)) do
    local op = c[1]
    if op == "M" then
      sx, sy = X(c[2]), Y(c[3])
      px, py = sx, sy
    elseif op == "L" then
      local x, y = X(c[2]), Y(c[3])
      edge(acc, W, h, px, py, x, y)
      px, py = x, y
    elseif op == "Q" then
      local x, y = X(c[4]), Y(c[5])
      curve(acc, W, h, px, py, X(c[2]), Y(c[3]), x, y)
      px, py = x, y
    elseif op == "Z" and (px ~= sx or py ~= sy) then
      edge(acc, W, h, px, py, sx, sy)
      px, py = sx, sy
    end
  end

  local cov = ffi.new("float[?]", w * h)
  for y = 0, h - 1 do
    local sum = 0
    for x = 0, w - 1 do
      sum = sum + acc[y * W + x]
      local a = math.abs(sum)
      cov[y * w + x] = a < 1 and a or 1
    end
  end
  local mask = { cov = cov, w = w, h = h, left = left, top = top }
  masks[key] = mask
  return mask
end

---@class ticker.TextGlyph
---@field ch string the character
---@field x number the pen position (the glyph's origin), in pixels
---@field y number the baseline, in pixels from the top
---@field em number pixels per em
---@field color string "#rrggbb"

-- Glyphs drawn on a transparent w×h image; returns RGBA (straight alpha, rows top to bottom).
---@param o { w: integer, h: integer, glyphs: ticker.TextGlyph[] }
function M.text(o)
  local W, H = o.w, o.h
  local buf = ffi.new("uint8_t[?]", W * H * 4)
  for _, g in ipairs(o.glyphs) do
    local m = M.glyph(g.ch, g.em)
    if m then
      local c = rgb3(g.color)
      local ox, oy = math.floor(g.x + 0.5) + m.left, math.floor(g.y + 0.5) + m.top
      for y = math.max(0, -oy), math.min(m.h, H - oy) - 1 do
        for x = math.max(0, -ox), math.min(m.w, W - ox) - 1 do
          local a = m.cov[y * m.w + x]
          if a > 0.002 then
            over(buf, ((oy + y) * W + ox + x) * 4, c, a)
          end
        end
      end
    end
  end
  return ffi.string(buf, W * H * 4)
end

return M
