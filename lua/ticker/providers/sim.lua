-- Simulated prices: seeded random walks with live ticks. For offline work, tests and screenshots.
local meta = require "ticker.meta"
local time = require "ticker.time"

local M = {}

-- Park–Miller generator: deterministic per seed, exact in doubles.
local function rng(seed)
  local s = seed % 2147483646 + 1
  return function()
    s = (s * 16807) % 2147483647
    return s / 2147483647
  end
end

local function gauss(r)
  return math.sqrt(-2 * math.log(math.max(r(), 1e-12))) * math.cos(2 * math.pi * r())
end

local function hash(str)
  local h = 5381
  for i = 1, #str do
    h = (h * 33 + str:byte(i)) % 2147483647
  end
  return h
end

-- points per period, the time they cover, and the trading days in it
-- stylua: ignore
local SHAPES = {
  ["1D"] = { n = 78,  span = 6.5 * 3600,   days = 1 },
  ["5D"] = { n = 65,  span = 5 * 86400,    days = 5 },
  ["1M"] = { n = 147, span = 30 * 86400,   days = 21 },
  ["6M"] = { n = 126, span = 182 * 86400,  days = 126 },
  ["1Y"] = { n = 252, span = 365 * 86400,  days = 252 },
  ["5Y"] = { n = 260, span = 1826 * 86400, days = 1260 },
}

local P = {}
P.__index = P

function M.new()
  -- it models a stock market (New York times, a 9:30–16:00 day) that never closes
  return setmetatable(
    { kind = "sim", session = false, ny_time = true, label = "simulated data", interval = 2, syms = {} },
    P
  )
end

function P:sym(sym)
  local s = self.syms[sym]
  if not s then
    local k = meta.known[sym] or {}
    local h = hash(sym)
    local price = k.price or (20 + h % 400 + (h % 100) / 100)
    s =
      { price = price, base = price, vol = k.vol or 0.02, drift = k.drift or 0.1, volume = k.volume, shares = k.shares }
    self.syms[sym] = s
  end
  return s
end

-- Move every price a little, pulled gently back towards where it started.
function P:quotes(list, cb)
  local out = {}
  for _, sym in ipairs(list) do
    local s = self:sym(sym)
    if s.started then
      s.price = s.price * math.exp(s.vol * 0.06 * gauss(math.random) - 0.08 * math.log(s.price / s.base))
    end
    s.started = true
    local volume = s.volume and s.volume * (0.7 + 0.6 * rng(hash(sym .. os.date "%Y%m%d"))())
    out[sym] = { price = s.price, t = os.time(), volume = volume, shares = s.shares }
  end
  vim.schedule(function()
    cb(nil, out)
  end)
end

-- A walk generated backwards from the current price, so every period ends where the quote is.
-- Momentum makes trends look real; long periods are calmer so the yearly drift shows through.
function P:bars(list, pkey, cb)
  local shape = SHAPES[pkey]
  local now = os.time()
  local out = {}
  for _, sym in ipairs(list) do
    local s = self:sym(sym)
    local n = shape.n
    local r = rng(hash(sym .. pkey))
    local sigma = s.vol * math.sqrt(shape.days / n) * (shape.days > 5 and 0.55 or 1)
    local mu = s.drift * (shape.days / 252) / n
    local prev = 0
    local c, t = {}, {}
    c[n] = s.price
    for i = n, 2, -1 do
      prev = 0.45 * prev + 0.9 * sigma * gauss(r)
      c[i - 1] = c[i] / math.exp(mu + prev)
    end
    local b = { t = t, c = c, step = shape.span / (n - 1) }
    if pkey == "1D" then
      -- today's session, start to finish
      local open, close = time.session(now)
      for i = 1, n do
        t[i] = math.floor(open + (close - open) * (i - 1) / n)
      end
      b.session, b.step = { open, close }, (close - open) / n
    else
      for i = 1, n do
        t[i] = math.floor(now - shape.span * (n - i) / (n - 1))
      end
    end
    out[sym] = b
  end
  vim.schedule(function()
    cb(nil, out)
  end)
end

return M
