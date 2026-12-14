-- One data store for every view: the watchlist, quotes, bar series and feed status,
-- plus the scheduler that keeps them fresh. It runs only while at least one view is open.
local cfg = require "ticker.config"
local time = require "ticker.time"

local M = {}

-- stylua: ignore
M.periods = {
  { key = "1D", caption = "Past day",      axis = "hm",   point = "hm" },
  { key = "5D", caption = "Past 5 days",   axis = "wd",   point = "wd_hm" },
  { key = "1M", caption = "Past month",    axis = "md",   point = "wd_md" },
  { key = "6M", caption = "Past 6 months", axis = "mon",  point = "md_y" },
  { key = "1Y", caption = "Past year",     axis = "mon",  point = "md_y" },
  { key = "5Y", caption = "Past 5 years",  axis = "year", point = "md_y" },
}

-- how long each period's bars stay fresh, in seconds
local TTL = { ["1D"] = 300, ["5D"] = 1800, ["1M"] = 3600, ["6M"] = 21600, ["1Y"] = 21600, ["5Y"] = 86400 }

-- "stocks" (your Alpaca key) | "crypto" (no key needed) | "sim" | "locked" (you picked stocks without a key: the
-- views show your watchlist without prices and how to connect, and nothing is fetched)
M.mode = nil
M.market = nil -- the market you switched to ("stocks" | "crypto"); nil until you switch, then config.market
M.provider = nil
M.list = {} -- symbols in watchlist order
M.info = {} -- sym -> { sym, label, name, info, kind, lookup }
M.missing = {} -- sym -> true: Alpaca doesn't list it
M.quotes = {} -- sym -> { price, t, open, high, low, volume, prev_close, day_t }
M.bars = {} -- sym -> period key -> { t = {}, c = {}, step, fetched, session? }
M.flash = {} -- sym -> "up" | "down" for a moment after a price moves
M.status = { state = "loading" } -- state: loading | live | closed | stale | auth; as_of: epoch
M.pulse = false

local subs = {}
local timer
local inflight = {}
local last_quotes = 0
local backoff, next_try = 0, 0
local wanted
local views = {}
local last_save = 0
local names_next, names_run = 0, nil

local function notify(what)
  views = {}
  for id, fn in pairs(subs) do
    local ok, err = pcall(fn, what or {})
    if not ok then
      vim.notify_once(("ticker (%s): %s"):format(id, err), vim.log.levels.ERROR)
    end
  end
end

function M.clean_sym(s)
  s = type(s) == "string" and s:upper() or nil
  return s and #s <= 15 and s:match "^[A-Z0-9][A-Z0-9%./%-]*$" or nil
end

---------------------------------------------------------------- cache

local function save_cache(force)
  if not M.mode or M.mode == "sim" or M.mode == "locked" then
    return
  end
  local now = os.time()
  if not force and now - last_save < 60 then
    return
  end
  last_save = now
  local quotes, bars = {}, {}
  for _, sym in ipairs(M.list) do
    quotes[sym], bars[sym] = M.quotes[sym], M.bars[sym]
  end
  require("ticker.cache").save(M.mode, { saved = now, quotes = quotes, bars = bars })
end

local function valid_series(s)
  if type(s) ~= "table" or type(s.t) ~= "table" or type(s.c) ~= "table" or #s.t ~= #s.c then
    return false
  end
  for i = 1, #s.t do
    if type(s.t[i]) ~= "number" or type(s.c[i]) ~= "number" then
      return false
    end
  end
  return true
end

local function load_cache()
  if M.mode == "sim" or M.mode == "locked" then
    return
  end
  local c = require("ticker.cache").load(M.mode)
  if not c then
    return
  end
  for _, sym in ipairs(M.list) do
    local q = type(c.quotes) == "table" and c.quotes[sym]
    if type(q) == "table" and type(q.price) == "number" then
      M.quotes[sym] = q
    end
    local b = type(c.bars) == "table" and c.bars[sym]
    for pkey, s in pairs(type(b) == "table" and b or {}) do
      if TTL[pkey] and valid_series(s) then
        M.bars[sym] = M.bars[sym] or {}
        M.bars[sym][pkey] = s
      end
    end
  end
  if type(c.saved) == "number" then
    M.status = { state = "loading", as_of = c.saved }
  end
end

---------------------------------------------------------------- names

-- Show what Alpaca said about `sym` (an entry from ticker.names).
local function apply_name(sym, e)
  local info = M.info[sym]
  if not (info and e) then
    return
  end
  M.missing[sym] = e.missing
  info.name = e.name or info.name
end

-- Ask Alpaca the names of the stocks known only by their symbols, one at a time; each shows as it arrives.
local function fetch_names()
  local names = require "ticker.names"
  local todo = {}
  for _, sym in ipairs(M.list) do
    if M.info[sym].lookup and not names.get(sym) then
      todo[#todo + 1] = sym
    end
  end
  if #todo == 0 then
    names_next = math.huge -- until the watchlist is built again
    return
  end
  local run, i = {}, 0
  names_run = run
  local function nxt()
    i = i + 1
    if names_run ~= run then
      return -- the watchlist was built again
    elseif not todo[i] then
      names_run = nil
      return
    end
    local sym = todo[i]
    M.provider:asset(sym, function(err, asset)
      if names_run ~= run then
        return
      end
      if err then
        -- the names wait; the prices don't depend on them
        names_run, names_next = nil, os.time() + (err.kind == "auth" and 86400 or 600)
        return
      end
      apply_name(sym, names.put(sym, asset))
      notify { names = true }
      nxt()
    end)
  end
  nxt()
end

---------------------------------------------------------------- setup

-- Pick the mode and build the watchlist. Returns true when anything changed.
function M.init(force)
  local o = cfg.options
  local keys = require "ticker.keys"
  local market = M.market or o.market
  local mode
  if o.provider == "sim" then
    mode = "sim"
  elseif market == "stocks" and keys.alpaca() then
    mode = "stocks"
  elseif M.market == "stocks" then
    mode = "locked" -- only when you picked stocks: without a key, the views open on live crypto
  else
    mode = "crypto"
  end
  if M.mode == mode and not force then
    return false
  end

  if M.mode then
    save_cache(true)
  end
  M.mode = mode
  if mode == "sim" then
    M.provider = require("ticker.providers.sim").new()
  elseif mode == "locked" then
    M.provider = { kind = "locked", label = "Alpaca" } -- fetches nothing: step() skips it
  else
    M.provider = require("ticker.providers.alpaca").new(
      mode == "stocks" and "stocks" or "crypto",
      mode == "stocks" and keys.alpaca() or nil,
      o.alpaca
    )
  end

  M.list, M.info = {}, {}
  local meta = require "ticker.meta"
  for _, entry in ipairs(mode == "crypto" and o.crypto or o.stocks) do
    local sym = M.clean_sym(type(entry) == "table" and entry[1] or entry)
    if sym and not M.info[sym] then
      M.list[#M.list + 1] = sym
      M.info[sym] = meta.info(sym, entry)
    end
  end
  if #M.list == 0 then
    local sym = mode == "crypto" and "BTC/USD" or "SPY"
    M.list, M.info = { sym }, { [sym] = meta.info(sym) }
  end

  M.quotes, M.bars, M.flash, M.missing = {}, {}, {}, {}
  M.status = { state = mode == "locked" and "locked" or "loading" }
  inflight, last_quotes, backoff, next_try, views = {}, 0, 0, 0, {}
  names_next, names_run = 0, nil
  load_cache()
  if mode == "stocks" then
    local names = require "ticker.names"
    for _, sym in ipairs(M.list) do
      if M.info[sym].lookup then
        apply_name(sym, names.get(sym))
      end
    end
  end
  return true
end

-- Re-read keys and settings, switching mode if needed, and tell the views to rebuild.
function M.reload()
  require("ticker.keys").reset()
  require("ticker.alerts").retry()
  M.init(true)
  notify { reset = true }
end

-- Show "stocks" or "crypto". Stocks without your key show the watchlist without prices and how to connect
-- (mode "locked"); nothing asks for the key until you choose to enter it.
function M.set_market(market)
  if cfg.options.provider == "sim" then
    vim.notify('ticker: showing simulated prices (provider = "sim")', vim.log.levels.INFO)
    return false
  end
  M.market = market
  if M.init() then
    notify { reset = true }
  end
  return true
end

-- the market on screen: "locked" shows stocks
function M.shown_market()
  return M.mode == "locked" and "stocks" or M.mode
end

function M.toggle_market()
  return M.set_market(M.shown_market() == "stocks" and "crypto" or "stocks")
end

-- Open Alpaca's site, where a free account gets a key. Returns false when no browser could be opened.
M.signup_url = "https://app.alpaca.markets"
function M.open_signup()
  local ok, cmd, err = pcall(vim.ui.open, M.signup_url)
  local why = not ok and cmd or err
  if why then
    vim.notify(
      ("ticker: couldn't open a browser (%s). Go to %s to get a key."):format(tostring(why), M.signup_url),
      vim.log.levels.WARN
    )
  end
  return not why
end

---------------------------------------------------------------- market hours

-- Is the stock market open now? Weekdays 9:30–16:00 New York, corrected by what the data says:
-- a session day without a daily bar is a holiday, and half an hour without trades is an early close.
function M.market_open(now)
  if not (M.provider and M.provider.session) then
    return true
  end
  now = now or os.time()
  local open, close, wd = time.session(now)
  if wd == 0 or wd == 6 or now < open or now >= close then
    return false
  end
  if now - open > 1800 then
    local day, trade = 0, 0
    for _, q in pairs(M.quotes) do
      day, trade = math.max(day, q.day_t or 0), math.max(trade, q.t or 0)
    end
    if day > 0 and day < open - 12 * 3600 then
      return false
    end
    if trade > 0 and now - trade > 1800 then
      return false
    end
  end
  return true
end

-- Is the last point of a chart the live price? Always for crypto and the simulator; for stocks only in session.
local function live()
  return not M.provider.session or M.market_open()
end

---------------------------------------------------------------- fetching

local function failed(err)
  local now = os.time()
  if err.kind == "auth" then
    M.status = { state = "auth", as_of = M.status.as_of }
    next_try = now + 600
  else
    backoff = math.min(300, math.max(15, backoff * 2))
    next_try = now + backoff
    local msg = err.kind == "rate" and "rate limited" or err.msg or ("HTTP " .. tostring(err.status or "?"))
    M.status = { state = "stale", as_of = M.status.as_of, msg = msg }
  end
  notify { status = true }
end

local function newest_trade()
  local t = 0
  for _, q in pairs(M.quotes) do
    t = math.max(t, q.t or 0)
  end
  return t > 0 and t or nil
end

-- The price shown for quote `q` of "stocks" or "crypto", and when it was the price: the bid/ask midpoint where
-- configured and while the market is `open`, so a stock's official close stays on screen overnight; else the last
-- trade.
function M.shown_price(kind, q, open)
  if cfg.options.price[kind] == "mid" and open and q.mid then
    return q.mid, os.time()
  end
  return q.price, q.t
end

local function fetch_quotes()
  inflight.quotes = true
  local mode = M.mode
  M.provider:quotes(M.list, function(err, q)
    inflight.quotes = nil
    if mode ~= M.mode then
      return -- the mode changed while this was in flight
    end
    last_quotes = os.time()
    if err then
      return failed(err)
    end
    backoff = 0

    local kind, open = M.provider.crypto and "crypto" or "stocks", live()
    local moved = false
    for sym, nq in pairs(q) do
      nq.last = nq.price
      nq.price, nq.at = M.shown_price(kind, nq, open)
      local old = M.quotes[sym]
      if old and old.price ~= nq.price then
        M.flash[sym] = nq.price > old.price and "up" or "down"
        moved = true
      end
      M.quotes[sym] = nq
    end

    if M.provider.session and not M.market_open() then
      M.status = { state = "closed", as_of = newest_trade() }
    else
      M.status = { state = "live", as_of = os.time() }
    end
    M.pulse = not M.pulse
    require("ticker.alerts").feed(M.mode, q)
    notify { quotes = true }

    if moved then
      vim.defer_fn(function()
        M.flash = {}
        notify { flash = true }
      end, 700)
    end
    save_cache()
  end)
end

local function due(sym, pkey)
  local b = M.bars[sym] and M.bars[sym][pkey]
  if not b then
    return true
  end
  if M.provider.kind == "sim" then
    return false
  end
  local ttl = TTL[pkey]
  if M.provider.session and not M.market_open() then
    ttl = math.max(ttl, 1800)
  end
  return os.time() - (b.fetched or 0) >= ttl
end

local function fetch_bars(list, pkey)
  local key = pkey .. ":" .. table.concat(list, ",")
  if inflight[key] then
    return
  end
  inflight[key] = true
  local mode = M.mode
  M.provider:bars(list, pkey, function(err, out)
    inflight[key] = nil
    if mode ~= M.mode then
      return
    end
    if err then
      return failed(err)
    end
    local now = os.time()
    for _, sym in ipairs(list) do
      local b = out[sym] or { t = {}, c = {} } -- no bars is an answer too: nothing traded
      b.fetched = now
      M.bars[sym] = M.bars[sym] or {}
      M.bars[sym][pkey] = b
    end
    notify { bars = true }
    save_cache()
  end)
end

-- Called every second while a view is open: fetch whatever is due.
function M.step()
  if not M.provider or M.mode == "locked" then
    return
  end
  local now = os.time()
  if now < next_try then
    return
  end

  local every = M.provider.interval or (M.provider.crypto and cfg.options.refresh.crypto) or cfg.options.refresh.live
  if M.provider.session and not M.market_open() then
    every = cfg.options.refresh.closed
  end
  if not inflight.quotes and now - last_quotes >= every then
    fetch_quotes()
  end

  -- the day's bars for every card, in one request
  for _, sym in ipairs(M.list) do
    if due(sym, "1D") then
      fetch_bars(M.list, "1D")
      break
    end
  end

  -- the selected symbol's period, when it isn't 1D
  if wanted and M.info[wanted.sym] and wanted.pkey ~= "1D" and due(wanted.sym, wanted.pkey) then
    fetch_bars({ wanted.sym }, wanted.pkey)
  end

  if M.mode == "stocks" and M.provider.asset and not names_run and now >= names_next then
    fetch_names()
  end
end

---------------------------------------------------------------- subscriptions

function M.subscribe(id, fn)
  M.init()
  require("ticker.alerts").start()
  subs[id] = fn
  if not timer then
    timer = vim.uv.new_timer()
    timer:start(0, 1000, vim.schedule_wrap(M.step))
  end
end

function M.unsubscribe(id)
  subs[id] = nil
  if next(subs) == nil and timer then
    timer:stop()
    timer:close()
    timer = nil
    save_cache(true)
  end
end

function M.running()
  return timer ~= nil
end

-- The views show `sym` over period `pi`: make sure its bars get fetched.
function M.want(sym, pi)
  wanted = { sym = sym, pkey = M.periods[pi].key }
  if timer then
    vim.schedule(M.step)
  end
end

function M.refresh_now()
  last_quotes, next_try, backoff = 0, 0, 0
  for _, per in pairs(M.bars) do
    for _, b in pairs(per) do
      b.fetched = 0
    end
  end
  if timer then
    M.step()
  end
end

---------------------------------------------------------------- what the views read

-- The value the day's change is measured from: the previous close for stocks, 24 hours ago for crypto.
function M.day_ref(sym)
  local q = M.quotes[sym]
  if M.provider.session then
    return q and q.prev_close
  end
  local b = M.bars[sym] and M.bars[sym]["1D"]
  if b and #b.c > 0 then
    return b.c[1]
  end
  return q and q.prev_close
end

-- change and percentage change over the day, or nil
function M.day_change(sym)
  local q, ref = M.quotes[sym], M.day_ref(sym)
  if not (q and ref and ref ~= 0) then
    return nil
  end
  return q.price - ref, (q.price - ref) / ref * 100
end

-- the day's closes, ending at the live price: for sparklines
function M.day_series(sym)
  local b = M.bars[sym] and M.bars[sym]["1D"]
  if not b or #b.c < 2 then
    return nil
  end
  local vals = vim.list_slice(b.c)
  local q = M.quotes[sym]
  if q and live() then
    vals[#vals] = q.price
  end
  return vals
end

local function build_view(sym, pi, cw)
  local pkey = M.periods[pi].key
  local b = M.bars[sym] and M.bars[sym][pkey]
  if not b or #b.c == 0 or cw < 2 then
    return nil
  end
  local q = M.quotes[sym]
  local is_live = live()
  local vals, times = {}, {}
  local n = #b.c

  if pkey == "1D" and b.session then
    -- columns are clock positions in the session, so a session in progress fills only part of the chart
    local open, close = b.session[1], b.session[2]
    local stop = b.t[n] + (b.step or 300)
    if is_live then
      stop = math.max(stop, os.time())
    end
    local j = 1
    for i = 1, cw do
      local T = open + (close - open) * (i - 1) / (cw - 1)
      if T > stop then
        break
      end
      while j < n and b.t[j + 1] <= T do
        j = j + 1
      end
      vals[i], times[i] = b.c[j], T
    end
    if #vals == 0 then
      vals[1], times[1] = b.c[1], b.t[1]
    end
  else
    for i = 1, cw do
      local j = 1 + math.floor((i - 1) * (n - 1) / (cw - 1) + 0.5)
      vals[i], times[i] = b.c[j], b.t[j]
    end
  end

  local count = #vals
  if is_live and q and q.price then
    vals[count] = q.price
  end
  local ref = vals[1]
  if pkey == "1D" then
    ref = M.day_ref(sym) or ref
  end
  return { vals = vals, times = times, n = count, ref = ref, session = pkey == "1D" and b.session or nil }
end

-- A chart-ready series for `sym` over period `pi`, `cw` columns wide: { vals, times, n, ref, session? }.
-- nil until the bars arrive. Cached until the next data update.
function M.view(sym, pi, cw)
  local key = sym .. "|" .. pi .. "|" .. cw
  local v = views[key]
  if v == nil then
    v = build_view(sym, pi, cw) or false
    views[key] = v
  end
  return v or nil
end

-- Still waiting for `sym`'s first bars over period `pi`? (After an answer, even an empty one, it isn't.)
function M.loading(sym, pi)
  return not (M.bars[sym] and M.bars[sym][M.periods[pi].key])
end

-- What an empty chart says, and a spinner frame while it is still loading (asked from `view`'s "chart").
function M.empty_chart(sym, pi, view, long)
  local st = M.status.state
  if st == "auth" then
    return long and "Alpaca rejected the key" or "Key rejected"
  elseif M.missing[sym] then
    return long and ("Alpaca doesn't list " .. sym) or "Not on Alpaca"
  elseif not M.loading(sym, pi) then
    return "No trades in this period"
  elseif st == "stale" then
    return "Can't reach Alpaca"
  end
  return "Loading " .. sym, require("ticker.ui.spinner").frame(view, "chart")
end

function M.caption(pi)
  local per = M.periods[pi]
  if per.key == "1D" and M.provider.kind == "crypto" then
    return "Past 24 hours"
  end
  return per.caption
end

-- a time label in the period's style; New York time for stocks
function M.time_label(t, kind)
  return time.fmt(t, kind, M.provider.ny_time)
end

-- the label under the crosshair
function M.point_label(v, col, pi)
  local per = M.periods[pi]
  -- crypto's day spans two dates, so its times carry the weekday
  local kind = per.key == "1D" and M.provider.kind == "crypto" and "wd_hm" or per.point
  local s = M.time_label(v.times[col], kind)
  if M.provider.ny_time and (per.key == "1D" or per.key == "5D") then
    s = s .. " ET"
  end
  return s
end

-- Label and value pairs for the board's stats row.
function M.stats(sym, pi, v)
  local fmt = require "ticker.format"
  local key = M.periods[pi].key
  local q = M.quotes[sym] or {}
  local like = q.price or (v and v.vals[v.n])
  local lo, hi
  if v then
    lo, hi = math.huge, -math.huge
    for i = 1, v.n do
      lo, hi = math.min(lo, v.vals[i]), math.max(hi, v.vals[i])
    end
  end
  if key == "1D" and M.provider.session and q.high and q.low then
    lo, hi = q.low, q.high
  end
  local function p(x)
    return x and fmt.price(x, like) or "—"
  end

  if M.mode == "stocks" then
    return {
      { "OPEN", p(q.open) },
      { "HIGH · " .. key, p(hi) },
      { "LOW · " .. key, p(lo) },
      { "PREV CLOSE", p(q.prev_close) },
      { "VOLUME · " .. M.provider.feed:upper(), q.volume and fmt.big(q.volume) or "—" },
    }
  elseif M.mode == "crypto" then
    local range = lo and hi and lo > 0 and ("%.2f%%"):format((hi - lo) / lo * 100) or "—"
    return {
      { "OPEN · " .. key, p(v and v.vals[1]) },
      { "HIGH · " .. key, p(hi) },
      { "LOW · " .. key, p(lo) },
      { "RANGE · " .. key, range },
    }
  end
  local day = M.bars[sym] and M.bars[sym]["1D"]
  return {
    { "OPEN", p(day and day.c[1]) },
    { "HIGH · " .. key, p(hi) },
    { "LOW · " .. key, p(lo) },
    { "VOLUME", q.volume and fmt.big(q.volume) or "—" },
    { "MKT CAP", q.shares and q.price and fmt.big(q.shares * q.price) or "—" },
  }
end

return M
