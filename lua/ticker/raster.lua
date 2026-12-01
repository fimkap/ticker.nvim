-- Pixels for the Kitty renderer: an anti-aliased area chart, rasterised in Lua into an RGBA buffer.
-- The curve is a monotone cubic through the points, so it is smooth but never overshoots a high or low.
local ffi = require "ffi"

local M = {}

function M.rgb(hex)
  return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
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

---@class ticker.AreaOpts
---@field vals number[] values, one per chart column
---@field n integer how many columns have data (a session in progress fills only part of the chart)
---@field cols integer chart width in cells
---@field ref number? the reference value, drawn as a dotted line
---@field bot number value at the bottom edge
---@field top number value at the top edge
---@field w integer image width in pixels
---@field h integer image height in pixels
---@field color string "#rrggbb" of the line and fill
---@field rule string "#rrggbb" of the dotted reference line
---@field dot boolean? mark the last point (the live price)

-- Returns the image as an RGBA string (straight alpha, rows top to bottom).
---@param o ticker.AreaOpts
function M.area(o)
  local W, H, n = o.w, o.h, o.n
  local buf = ffi.new("uint8_t[?]", W * H * 4)
  local cr, cg, cb = M.rgb(o.color)
  local cell = W / o.cols
  local lw = math.max(1.6, H / 110) -- stroke width
  local scale = H / (o.top - o.bot)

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
  for x = 0, last_px + 1 do
    Y[x] = y_at(math.min(x, x_end))
  end

  local function blend(i, a)
    -- every chart pixel shares one colour, so alpha compositing reduces to combining coverage
    local old = buf[i + 3] / 255
    local out = 1 - (1 - old) * (1 - a)
    buf[i], buf[i + 1], buf[i + 2] = cr, cg, cb
    buf[i + 3] = math.floor(out * 255 + 0.5)
  end

  -- the fill: fades from the top of the chart to the bottom, with an anti-aliased top edge
  for px = 0, last_px do
    local right = math.min(px + 1, x_end)
    local width = clamp(right - px, 0, 1) -- partial last column
    local yc = (Y[px] + Y[px + 1]) / 2
    for py = math.max(0, math.floor(yc)), H - 1 do
      local cov = clamp(py + 1 - yc, 0, 1) * width
      if cov > 0 then
        local a = (0.05 + 0.4 * (1 - (py + 0.5) / H)) * cov
        blend((py * W + px) * 4, a)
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
        blend((py * W + px) * 4, a)
      end
    end
  end

  -- the live price: a dot at the end of the line
  if o.dot then
    local cx, cy, r = x_end - (n >= o.cols and cell / 2 or 0), ys[n], lw * 1.9
    for py = math.max(0, math.floor(cy - r - 1)), math.min(H - 1, math.ceil(cy + r + 1)) do
      for px = math.max(0, math.floor(cx - r - 1)), math.min(W - 1, math.ceil(cx + r + 1)) do
        local d = math.sqrt((px + 0.5 - cx) ^ 2 + (py + 0.5 - cy) ^ 2)
        local a = clamp(r + 0.5 - d, 0, 1)
        if a > 0 then
          blend((py * W + px) * 4, a)
        end
      end
    end
  end

  -- the reference line, dotted, only where nothing else is drawn
  if o.ref then
    local rr, rg, rb = M.rgb(o.rule)
    local py = math.floor((o.top - o.ref) * scale)
    if py >= 0 and py < H then
      local dash = math.max(2, math.floor(cell / 5 + 0.5))
      for px = 0, W - 1 do
        local i = (py * W + px) * 4
        if math.floor(px / dash) % 2 == 0 and buf[i + 3] < 8 then
          buf[i], buf[i + 1], buf[i + 2], buf[i + 3] = rr, rg, rb, 200
        end
      end
    end
  end

  return ffi.string(buf, W * H * 4)
end

return M
