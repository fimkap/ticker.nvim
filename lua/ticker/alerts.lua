-- Price alerts: "tell me when NVDA reaches 190". Each one fires once. They are checked for as long as Neovim runs,
-- with or without a view open, and with none waiting nothing runs: no timer, no network. Setting, listing and
-- drawing them is in ui/alerts.lua.
--
-- They live in stdpath("state")/ticker/alerts.json, which every open Neovim shares:
--   waiting  { sym, market, price, dir = "above" | "below", set = epoch }
--   fired    the same plus { at = the price reached, now = the price then, fired = epoch, told = boolean }
-- A fired alert moves from one list to the other under a lock, so only one Neovim announces it. It stays in `fired`
-- until you have looked at its symbol, in case you missed the message.
local api, uv = vim.api, vim.uv
local cfg = require "ticker.config"
local fmt = require "ticker.format"
local time = require "ticker.time"

local M = {}

local KEEP = 50 -- fired alerts kept at most
local state = { waiting = {}, fired = {} }
local stamp -- the file's modification time and size when it was last read
local timer
local focused = true
local checked = {} -- sym -> when this Neovim last saw its price
local watch = {} -- market -> { next = epoch, backoff = seconds, busy, ok = epoch of the last good check, err }
local warned

---------------------------------------------------------------- the file

-- simulated prices get their own file, so playing with them never touches your alerts
function M.path()
  local name = cfg.options.provider == "sim" and "alerts-sim.json" or "alerts.json"
  return vim.fs.joinpath(vim.fn.stdpath "state", "ticker", name)
end

local function valid(a)
  return type(a) == "table"
    and require("ticker.store").clean_sym(a.sym) == a.sym
    and (a.market == "stocks" or a.market == "crypto" or a.market == "sim")
    and (a.dir == "above" or a.dir == "below")
    and type(a.price) == "number"
    and a.price > 0
    and type(a.set) == "number"
end

local function read()
  local out = { waiting = {}, fired = {} }
  local f = io.open(M.path(), "r")
  if not f then
    return out
  end
  local ok, t = pcall(vim.json.decode, f:read "*a", { luanil = { object = true, array = true } })
  f:close()
  for name, list in pairs(out) do
    for _, a in ipairs(ok and type(t) == "table" and type(t[name]) == "table" and t[name] or {}) do
      if valid(a) and (name == "waiting" or type(a.at) == "number" and type(a.fired) == "number") then
        list[#list + 1] = a
      end
    end
  end
  return out
end

local function stamp_now()
  local st = uv.fs_stat(M.path())
  return st and table.concat({ st.mtime.sec, st.mtime.nsec, st.size }, ".")
end

-- With nothing left to keep, the file goes too: then a new Neovim doesn't even load this module.
local function write(d)
  local path = M.path()
  if #d.waiting == 0 and #d.fired == 0 then
    os.remove(path)
    return true
  end
  local f = io.open(path .. ".tmp", "w")
  if not f then
    return false
  end
  f:write(vim.json.encode(d))
  f:close()
  return uv.fs_rename(path .. ".tmp", path) ~= nil -- atomic, so nobody ever reads half a file
end

-- Run `fn` while no other Neovim can change the file. A lock left behind by a crash is taken over after 5 s.
local function locked(fn)
  vim.fn.mkdir(vim.fs.dirname(M.path()), "p")
  local lock = M.path() .. ".lock"
  local fd
  for _ = 1, 40 do
    local err, code
    fd, err, code = uv.fs_open(lock, "wx", 384)
    if fd or not (code == "EEXIST" or tostring(err):find "EEXIST") then
      break
    end
    local st = uv.fs_stat(lock)
    if st and os.time() - st.mtime.sec > 5 then
      os.remove(lock)
    else
      uv.sleep(5)
    end
  end
  if not fd then
    return false
  end
  uv.fs_close(fd)
  local ok, err = pcall(fn)
  os.remove(lock)
  if not ok then
    error(err, 0)
  end
  return true
end

local function untold()
  return vim.tbl_filter(function(f)
    return not f.told
  end, state.fired)
end

-- The timer runs only while there is something to watch or to say.
local function run()
  local want = #state.waiting > 0 or #untold() > 0
  if want and not timer then
    timer = uv.new_timer()
    timer:start(0, 1000, vim.schedule_wrap(M.step))
  elseif timer and not want then
    timer:stop()
    timer:close()
    timer = nil
  end
end

local function keep(d)
  state, stamp = d, stamp_now()
  run()
  if package.loaded["ticker.ui"] then
    require("ticker.ui").redraw()
  end
end

-- Change the shared lists: fn(d) edits { waiting, fired } as they are on disk now and returns a value when it
-- changed them. Returns that value, or nil and a reason when the file can't be written.
local function change(fn)
  local result, wrote
  local got = locked(function()
    local d = read()
    result = fn(d)
    wrote = not result or write(d)
    keep(wrote and d or read())
  end)
  if not (got and wrote) then
    return nil, "couldn't write " .. M.path()
  end
  return result
end

-- Pick up what another Neovim changed.
function M.sync()
  if stamp_now() ~= stamp then
    keep(read())
  end
end

---------------------------------------------------------------- the lists

local function same(a, b)
  return a.sym == b.sym and a.price == b.price and a.dir == b.dir
end

-- the waiting alerts, by symbol, then price
function M.waiting()
  local out = vim.list_slice(state.waiting)
  table.sort(out, function(a, b)
    if a.sym ~= b.sym then
      return a.sym < b.sym
    end
    return a.price < b.price
  end)
  return out
end

-- `sym`'s waiting alerts, and its last one that fired and that you haven't looked at yet
function M.of(sym)
  local fired
  for _, f in ipairs(state.fired) do
    fired = f.sym == sym and f or fired
  end
  return vim.tbl_filter(function(a)
    return a.sym == sym
  end, M.waiting()),
    fired
end

-- which prices watch `sym`: "stocks", "crypto", or "sim" with simulated ones
function M.market(sym)
  return cfg.options.provider == "sim" and "sim" or sym:find("/", 1, true) and "crypto" or "stocks"
end

-- A typed target as a price, given the price now: "190", "1,900.50", "$190", "+5%", "-3%". nil when it is none.
-- It is rounded to the decimals prices are shown with, so the alert is at exactly the price you see.
function M.parse(text, now)
  local s = vim.trim(text):gsub("−", "-"):gsub("^%$", "")
  local sign, pct = s:match "^([+-])%s*(%d*%.?%d+)%s*%%$"
  local n
  if pct then
    n = now * (1 + (sign == "-" and -1 or 1) * tonumber(pct) / 100)
  else
    local whole = s:match "^[^.]*"
    if whole:find(",", 1, true) then
      -- only as a thousands separator: "190,5" is not 1905
      if whole:gsub("^%d%d?%d?", "", 1):gsub(",%d%d%d", "") ~= "" then
        return nil
      end
      s = s:gsub(",", "")
    end
    n = s:match "^%d*%.?%d*$" and tonumber(s)
  end
  n = n and tonumber(fmt.plain(n))
  return n and n > 0 and n < math.huge and n or nil
end

-- Wait for `sym` to reach `price`, from `now`: above it, the alert waits for a rise, below it for a fall.
-- Returns the alert, or nil and why not.
function M.set(sym, price, now)
  if price == now then
    return nil, ("%s is at %s now"):format(sym, fmt.price(now))
  end
  local a = { sym = sym, market = M.market(sym), price = price, dir = price > now and "above" or "below" }
  a.set = os.time()
  local dup
  local ok, err = change(function(d)
    for _, b in ipairs(d.waiting) do
      dup = dup or same(a, b)
    end
    if not dup then
      d.waiting[#d.waiting + 1] = a
      return true
    end
  end)
  if dup then
    return nil, ("there is already an alert for %s at %s"):format(sym, fmt.price(price))
  end
  return ok and a, err
end

function M.remove(a)
  return change(function(d)
    for i, b in ipairs(d.waiting) do
      if same(a, b) then
        table.remove(d.waiting, i)
        return true
      end
    end
  end)
end

-- You have looked at `sym`: its fired alerts are done with.
function M.seen(sym)
  if not select(2, M.of(sym)) then
    return
  end
  change(function(d)
    local n = #d.fired
    d.fired = vim.tbl_filter(function(f)
      return f.sym ~= sym
    end, d.fired)
    return #d.fired < n
  end)
end

---------------------------------------------------------------- telling you

-- "NVDA rose to 190.12 (alert at 190.00)", with the price now when it has already gone back
function M.text(f)
  local up = f.dir == "above"
  local s = ("%s %s %s (alert at %s)"):format(
    f.sym:match "^[^/]+",
    up and "rose to" or "fell to",
    fmt.price(f.at, f.price),
    fmt.price(f.price)
  )
  if f.now and (up and f.now < f.price or not up and f.now > f.price) then
    s = s .. ", now " .. fmt.price(f.now, f.price)
  end
  return s
end

-- when it fired: "15:42", or "Mon 15:42" on another day
function M.when(f)
  return time.fmt(f.fired, os.date("%Y%j", f.fired) == os.date "%Y%j" and "hm" or "wd_hm")
end

-- Can a message reach you now? Not while this Neovim is in the background (another one may be in front; terminals
-- that don't report focus count as in front), nor while you type a command or answer a prompt, which it would cover.
function M.can_tell()
  local mode = api.nvim_get_mode()
  return focused and #api.nvim_list_uis() > 0 and not mode.blocking and not mode.mode:find "^[cr!]"
end

-- is `sym` on a watchlist, where a view shows its bell?
function M.listed(sym)
  for _, list in ipairs { cfg.options.stocks, cfg.options.crypto } do
    for _, entry in ipairs(list) do
      local s = type(entry) == "table" and entry[1] or entry
      if type(s) == "string" and s:upper() == sym then
        return true
      end
    end
  end
  return false
end

-- Is vim.notify Neovim's own? That one only prints a line at the bottom, which is easy to miss, so a popup shows
-- alongside. A notification plugin puts its own function (or callable table) there and has its own popups.
function M.plain_notify()
  return type(vim.notify) == "function" and debug.getinfo(vim.notify, "S").source:find "^@?vim[/.]_" ~= nil
end

-- Announce what fired, once across all Neovims. One line at most: more would stop you at "Press ENTER".
local function tell()
  if #untold() == 0 or not M.can_tell() then
    return
  end
  local news = change(function(d)
    local out, left = {}, {}
    for _, f in ipairs(d.fired) do
      if not f.told then
        f.told = true
        out[#out + 1] = f
      end
      if M.listed(f.sym) then -- one that no view shows has nothing to be looked at
        left[#left + 1] = f
      end
    end
    d.fired = left
    return #out > 0 and out
  end)
  if not news then
    return
  end
  local msg = M.text(news[1])
  if #news > 1 then
    msg = ("%d price alerts: %s"):format(
      #news,
      table.concat(
        vim.tbl_map(function(f)
          return f.sym:match "^[^/]+" .. " " .. fmt.price(f.at, f.price)
        end, news),
        ", "
      )
    )
  end
  msg = require("ticker.ui.draw").clip("ticker: " .. msg, math.max(40, vim.o.columns - 14))
  vim.notify(msg, vim.log.levels.WARN, { title = "Ticker" })
  if M.plain_notify() then
    require("ticker.ui.popup").show(news)
  end
end

---------------------------------------------------------------- checking

-- Regular market hours by the clock, plus a minute for the last bar to arrive. Holidays only cost a few requests:
-- no new trades, so nothing fires.
local function in_session(now)
  local open, close, wd = time.session(now)
  return wd >= 1 and wd <= 5 and now >= open and now < close + 60
end

-- The price with which `q` reaches alert `a`, or nil: the price now, if it is there. Between two checks a price can
-- also touch the target and go back, so where trades set the price, the last minute's and the day's highs and lows
-- count too, if their bar began after the alert was set.
local function reached(a, q)
  local up = a.dir == "above"
  local function past(x)
    return x and (up and x >= a.price or not up and x <= a.price)
  end
  if past(q.price) and not (q.at and q.at < a.set) then -- a trade from before the alert doesn't count either
    return q.price
  end
  if a.market == "stocks" and cfg.options.price.stocks == "trade" then
    for _, bar in ipairs { { q.min_t, q.min_high, q.min_low }, { q.day_t, q.high, q.low } } do
      local x = bar[up and 2 or 3]
      if bar[1] and bar[1] >= a.set and past(x) then
        return x
      end
    end
  end
end

-- New quotes for `market`, from the open view's feed or from our own check. Stocks fire in market hours; outside
-- them only the first look counts, so you hear about what happened while Neovim was closed.
function M.feed(market, quotes)
  local now = os.time()
  local open = market ~= "stocks" or in_session(now)
  local w = watch[market] or { next = 0 }
  watch[market], w.ok = w, now
  local hits = {}
  for _, a in ipairs(state.waiting) do
    local q = a.market == market and quotes[a.sym]
    local at = q and (open or not checked[a.sym]) and reached(a, q)
    if at then
      hits[#hits + 1] = { alert = a, at = at, now = q.price }
    end
  end
  for sym in pairs(quotes) do
    checked[sym] = now
  end
  if #hits == 0 then
    return
  end
  change(function(d)
    local any
    for _, hit in ipairs(hits) do
      for i, a in ipairs(d.waiting) do
        if same(a, hit.alert) then
          table.remove(d.waiting, i)
          a.at, a.now, a.fired, a.told = hit.at, hit.now, now, false
          d.fired[#d.fired + 1] = a
          any = true
          break
        end
      end
    end
    while #d.fired > KEEP do
      table.remove(d.fired, 1)
    end
    return any
  end)
  tell()
end

local function failed(w, market, err)
  if err.kind == "auth" then
    w.next = os.time() + 600
    w.err = "Alpaca rejected the key"
    if market == "stocks" and not warned then
      warned = true -- silence would look like a price that hasn't been reached
      vim.notify(
        "ticker: can't check your stock alerts, Alpaca rejected the key. Run :Ticker connect",
        vim.log.levels.WARN
      )
    end
    return
  end
  w.backoff = math.min(300, math.max(15, (w.backoff or 0) * 2))
  w.next = os.time() + w.backoff
  w.err = err.kind == "rate" and "rate limited" or err.msg or ("HTTP " .. tostring(err.status or "?"))
end

-- Ask for the prices of one market's alerts, when they are due. An open view already fetches its watchlist and
-- passes the quotes on (feed), so then only symbols it doesn't have come due.
local function check(market)
  local now = os.time()
  local w = watch[market] or { next = 0 }
  watch[market] = w
  if w.busy or now < w.next then
    return
  end

  local store = require "ticker.store"
  local every = market == "crypto" and cfg.options.refresh.crypto or cfg.options.refresh.live
  if store.running() and store.mode == market then
    every = every + 3
  end
  local open = market == "crypto" or in_session(now)
  local syms, due, had = {}, false, {}
  for _, a in ipairs(state.waiting) do
    if a.market == market and not had[a.sym] then
      had[a.sym] = true
      local age = checked[a.sym] and now - checked[a.sym]
      if not age or open and age >= every then
        due = true
      end
      if not age or open and age >= every / 2 then -- those soon due come along, so they share one request
        syms[#syms + 1] = a.sym
      end
    end
  end
  local creds = due and market == "stocks" and require("ticker.keys").alpaca() or nil
  if not due or market == "stocks" and not creds then
    return
  end

  w.busy = true
  require("ticker.providers.alpaca").new(market, creds, cfg.options.alpaca):quotes(syms, function(err, quotes)
    if watch[market] ~= w then
      return -- settings or the key changed meanwhile
    end
    w.busy = nil
    if err then
      return failed(w, market, err)
    end
    w.backoff, w.err = 0, nil
    for _, sym in ipairs(syms) do
      local q = quotes[sym]
      if q then
        q.price, q.at = store.shown_price(market, q, open)
      else
        checked[sym] = os.time() -- Alpaca has no price for it; ask again at the usual pace
      end
    end
    M.feed(market, quotes)
  end)
end

-- Once a second while alerts wait.
function M.step()
  M.sync()
  tell()
  if cfg.options.provider ~= "sim" then -- simulated prices only exist in an open view, which feeds them to us
    check "stocks"
    check "crypto"
  end
end

-- how each market's checks are going, for :checkhealth
function M.health(market)
  return watch[market] or {}
end

function M.running()
  return timer ~= nil
end

---------------------------------------------------------------- starting

-- Read the alerts and watch them. Called at startup when there are any, and by the views.
local started
function M.start()
  M.sync()
  if started then
    return
  end
  started = true
  local group = api.nvim_create_augroup("TickerAlerts", {})
  api.nvim_create_autocmd("FocusLost", {
    group = group,
    callback = function()
      focused = false
    end,
  })
  api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      focused = true
      M.sync() -- another Neovim may have set or announced some
      tell()
    end,
  })
end

-- The key or the settings changed: check again at once.
function M.retry()
  watch, checked, warned = {}, {}, nil
  stamp = false -- the file may be another one now; false is never a stamp, so it is read again
  M.sync()
end

return M
