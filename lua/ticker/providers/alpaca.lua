-- Alpaca market data (https://docs.alpaca.markets). Crypto needs no key; stocks use your own.
-- One snapshots call covers the whole watchlist, one bars call all its charts.
local http = require "ticker.http"
local time = require "ticker.time"

local M = {}
local BASE = "https://data.alpaca.markets"

-- How each period is fetched: bar size, bar length in seconds, days to look back, and for stocks
-- which regular sessions to keep ("last": the latest one, a number: that many, "all": every one).
-- stylua: ignore
M.SPECS = {
  stocks = {
    ["1D"] = { tf = "5Min",  step = 300,    back = 5,    session = "last" },
    ["5D"] = { tf = "30Min", step = 1800,   back = 9,    session = 5 },
    ["1M"] = { tf = "1Hour", step = 3600,   back = 31,   session = "all" },
    ["6M"] = { tf = "1Day",  step = 86400,  back = 183 },
    ["1Y"] = { tf = "1Day",  step = 86400,  back = 366 },
    ["5Y"] = { tf = "1Week", step = 604800, back = 1827 },
  },
  crypto = {
    ["1D"] = { tf = "15Min", step = 900,    back = 1 },
    ["5D"] = { tf = "1Hour", step = 3600,   back = 5 },
    ["1M"] = { tf = "4Hour", step = 14400,  back = 30 },
    ["6M"] = { tf = "1Day",  step = 86400,  back = 183 },
    ["1Y"] = { tf = "1Day",  step = 86400,  back = 365 },
    ["5Y"] = { tf = "1Week", step = 604800, back = 1826 },
  },
}

local function num(x)
  return type(x) == "number" and x == x and x > -math.huge and x < math.huge and x or nil
end

-- Halfway between the best bid and ask, when the quote is usable: both sides present, not crossed,
-- and a spread under 5% of the price (anything wider is a stale or broken quote).
function M.midpoint(quote)
  local bid, ask = num(quote.bp), num(quote.ap)
  if not (bid and ask) or bid <= 0 or ask < bid then
    return nil
  end
  local mid = (bid + ask) / 2
  return (ask - bid) / mid <= 0.05 and mid or nil
end

-- Quotes from a snapshots response: stocks are keyed by symbol at the top level, crypto under "snapshots".
-- `price` is the last trade and `t` its time; `mid` is the bid/ask midpoint, which the store may show instead.
function M.parse_snapshots(body, list, crypto)
  local snaps = crypto and body.snapshots or body
  local out = {}
  if type(snaps) ~= "table" then
    return out
  end
  local function tbl(x)
    return type(x) == "table" and x or {}
  end
  for _, sym in ipairs(list) do
    local s = snaps[sym]
    if type(s) == "table" then
      local trade, minute, day, prev = tbl(s.latestTrade), tbl(s.minuteBar), tbl(s.dailyBar), tbl(s.prevDailyBar)
      local price = num(trade.p) or num(minute.c) or num(day.c)
      if price then
        out[sym] = {
          price = price,
          mid = M.midpoint(tbl(s.latestQuote)),
          t = time.parse(trade.t) or time.parse(minute.t) or time.parse(day.t),
          open = num(day.o),
          high = num(day.h),
          low = num(day.l),
          volume = num(day.v),
          day_t = time.parse(day.t),
          min_t = time.parse(minute.t), -- the last minute's bar, for price alerts
          min_high = num(minute.h),
          min_low = num(minute.l),
          prev_close = num(prev.c),
        }
      end
    end
  end
  return out
end

-- Keep regular-session bars (9:30–16:00 New York; hourly bars from 9:00, as they start on the hour),
-- then only the sessions the period asks for. A 1D series also records its session's open and close.
function M.trim(b, spec)
  if not spec.session then
    return b
  end
  local from = spec.step >= 3600 and 9 * 3600 or 9.5 * 3600
  local t, c = {}, {}
  for i, ti in ipairs(b.t) do
    local open, close = time.session(ti)
    local since_midnight = ti - (open - 9.5 * 3600)
    if since_midnight >= from and ti < close then
      t[#t + 1], c[#c + 1] = ti, b.c[i]
    end
  end

  if spec.session ~= "all" then
    local want = spec.session == "last" and 1 or spec.session
    local first, days, seen = #t + 1, 0, nil
    for i = #t, 1, -1 do
      local d = time.ny_day(t[i])
      if d ~= seen then
        days, seen = days + 1, d
        if days > want then
          break
        end
      end
      first = i
    end
    t, c = vim.list_slice(t, first), vim.list_slice(c, first)
  end

  local out = { t = t, c = c, step = b.step }
  if spec.session == "last" and #t > 0 then
    local open, close = time.session(t[1])
    out.session = { open, close }
  end
  return out
end

local P = {}
P.__index = P

---@param kind "stocks"|"crypto"
---@param creds {id: string, secret: string}|nil
function M.new(kind, creds, opts)
  local feed = opts and opts.feed or "iex"
  return setmetatable({
    kind = kind,
    crypto = kind == "crypto",
    creds = creds,
    feed = feed,
    session = kind == "stocks", -- stocks follow market hours; crypto trades around the clock
    ny_time = kind == "stocks", -- label times in New York time
    label = kind == "crypto" and "Alpaca crypto" or ("Alpaca · " .. feed:upper()),
  }, P)
end

function P:headers()
  return self.creds and { ["APCA-API-KEY-ID"] = self.creds.id, ["APCA-API-SECRET-KEY"] = self.creds.secret } or nil
end

function P:get(path, params, cb)
  local q = {}
  for k, v in pairs(params) do
    q[#q + 1] = k .. "=" .. http.encode(v)
  end
  table.sort(q)
  http.get(BASE .. path .. "?" .. table.concat(q, "&"), self:headers(), cb)
end

-- What people call a company, from the legal name Alpaca lists: "MongoDB, Inc. Class A Common Stock" → "MongoDB",
-- "Taiwan Semiconductor Manufacturing Company Ltd." → "Taiwan Semiconductor Manufacturing". nil for no name.
-- stylua: ignore
local SECURITY = { " Class %u%f[%A]", " Common Stock", " Common Share", " Ordinary Share", " American Depositary",
  " Depositary", " Sponsored ADR", " ADRs?%f[%A]", " ADS%f[%A]", ", Series ", " Series %d" }
-- stylua: ignore
local FORM = { "Inc%.?", "Incorporated", "Corp%.?", "Corporation", "Company", "Co%.", "Ltd%.?", "Limited", "plc",
  "PLC", "PBC", "N%.V%.", "S%.A%.", "AG", "SE", "LLC", "L%.P%." }
local SMALL = { of = true, ["and"] = true, the = true, ["for"] = true }
function M.short_name(name)
  if type(name) ~= "string" then
    return nil
  end
  local s = vim.trim((http.clean(name, 200):gsub("%s+", " ")))
  s = s:gsub(" %(The%)", ""):gsub("^The ", "") -- "Coca-Cola Company (The)", "The Walt Disney Company"
  for _, kind in ipairs(SECURITY) do -- the kind of security, and everything after it
    local at = s:find(kind)
    if at and at > 1 then
      s = s:sub(1, at - 1)
    end
  end
  if s:find " " and not s:find "%l" then -- "BERKSHIRE HATHAWAY": words of 4 letters or more, capitalised
    s = s:gsub("%a[%a&'%-]*", function(w)
      local l = w:lower()
      return SMALL[l] and l or #w > 3 and w:sub(1, 1) .. l:sub(2) or w
    end)
  end
  repeat -- then the legal form, possibly several: "… Company Ltd."
    local before = s
    for _, form in ipairs(FORM) do
      s = s:gsub(",? " .. form .. "$", "")
    end
    s = s:gsub("[%s,]+$", "")
  until s == before
  return s ~= "" and s or nil
end

-- Alpaca's trading API, which lists the assets: paper keys (PK…) work only on the paper host, live keys (AK…) only
-- on the other. The host that answers is remembered.
local TRADING = { paper = "https://paper-api.alpaca.markets", live = "https://api.alpaca.markets" }

-- A stock's listing: cb(nil, { name }) (name nil when Alpaca gives none we can use), cb(nil, false) when Alpaca
-- doesn't list the symbol, or cb(err).
function P:asset(sym, cb)
  local hosts = { self.trading }
  if not self.trading then
    local live_key = self.creds and self.creds.id:match "^AK"
    hosts = live_key and { TRADING.live, TRADING.paper } or { TRADING.paper, TRADING.live }
  end
  local function try(i)
    http.get(hosts[i] .. "/v2/assets/" .. http.encode(sym), self:headers(), function(err, body)
      if err and err.kind == "auth" and hosts[i + 1] then
        return try(i + 1)
      end
      if err and err.status ~= 404 then
        return cb(err)
      end
      self.trading = hosts[i]
      cb(nil, not err and { name = M.short_name(body.name) })
    end)
  end
  try(1)
end

function P:quotes(list, cb)
  local path = self.crypto and "/v1beta3/crypto/us/snapshots" or "/v2/stocks/snapshots"
  local params = { symbols = table.concat(list, ",") }
  if not self.crypto then
    params.feed = self.feed
  end
  self:get(path, params, function(err, body)
    if err then
      return cb(err)
    end
    cb(nil, M.parse_snapshots(body, list, self.crypto))
  end)
end

-- Bars for every symbol in `list`, following next_page_token (the limit counts bars across all symbols).
function P:bars(list, pkey, cb)
  local spec = M.SPECS[self.kind][pkey]
  local path = self.crypto and "/v1beta3/crypto/us/bars" or "/v2/stocks/bars"
  local params = {
    symbols = table.concat(list, ","),
    timeframe = spec.tf,
    start = time.iso(os.time() - spec.back * 86400),
    limit = 10000,
  }
  if not self.crypto then
    params.feed, params.adjustment = self.feed, "split"
  end

  local wanted = {}
  for _, s in ipairs(list) do
    wanted[s] = true
  end
  local out, pages = {}, 0

  local function page(token)
    params.page_token = token
    self:get(path, params, function(err, body)
      if err then
        return cb(err)
      end
      for sym, arr in pairs(type(body.bars) == "table" and body.bars or {}) do
        if wanted[sym] and type(arr) == "table" then
          local b = out[sym] or { t = {}, c = {}, step = spec.step }
          for _, bar in ipairs(arr) do
            local t = type(bar) == "table" and time.parse(bar.t)
            local c = type(bar) == "table" and num(bar.c)
            if t and c then
              b.t[#b.t + 1], b.c[#b.c + 1] = t, c
            end
          end
          out[sym] = b
        end
      end
      pages = pages + 1
      local nxt = body.next_page_token
      if type(nxt) == "string" and nxt ~= "" and pages < 20 then
        return page(nxt)
      end
      for sym, b in pairs(out) do
        out[sym] = M.trim(b, spec)
      end
      cb(nil, out)
    end)
  end

  page(nil)
end

return M
