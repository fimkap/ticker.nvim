-- Price alerts for you to see and use: the prompt that sets one, the list that removes them, and what the views
-- draw: a bell on the symbol, its alerts beside its name, and a line on the chart.
local alerts = require "ticker.alerts"
local cfg = require "ticker.config"
local fmt = require "ticker.format"

local M = {}

local function say(msg, level)
  vim.notify("ticker: " .. msg, level or vim.log.levels.INFO)
end

local function label(sym)
  return sym:match "^[^/]+" -- BTC for BTC/USD
end

local function words(a)
  return ("%s %s %s"):format(label(a.sym), a.dir == "above" and "rises to" or "falls to", fmt.price(a.price))
end

---------------------------------------------------------------- setting and removing

-- Call cb with `sym`'s price now: the one on screen when a view has fetched it, else asked from Alpaca. (A view's
-- price from the disk cache is too old: the alert could wait for the wrong direction.)
local function with_price(sym, cb)
  local store = require "ticker.store"
  local state, q = store.status.state, store.quotes[sym]
  if store.running() and q and (state == "live" or state == "closed") then
    return cb(q.price)
  end
  local market = alerts.market(sym)
  if market == "sim" then
    return say("simulated prices need an open view (:Ticker) and a symbol on it", vim.log.levels.WARN)
  end
  local creds = market == "stocks" and require("ticker.keys").alpaca() or nil
  if market == "stocks" and not creds then
    return say("stock alerts need an Alpaca key. Run :Ticker connect", vim.log.levels.WARN)
  end
  require("ticker.providers.alpaca").new(market, creds, cfg.options.alpaca):quotes({ sym }, function(err, quotes)
    if err then
      local why = err.kind == "auth" and "Alpaca rejected the key"
        or err.msg
        or ("Alpaca answered " .. (err.status or err.kind))
      return say(("can't get %s's price, so no alert was set: %s"):format(label(sym), why), vim.log.levels.ERROR)
    elseif not quotes[sym] then
      return say(("Alpaca has no price for %s"):format(sym), vim.log.levels.ERROR)
    end
    cb((store.shown_price(market, quotes[sym], market == "crypto")))
  end)
end

local function add(sym, text, now)
  local price = alerts.parse(text, now)
  if not price then
    return say(('"%s" isn\'t a price. Try 190, +5%% or -5%%'):format(vim.trim(text)), vim.log.levels.WARN)
  end
  local a, why = alerts.set(sym, price, now)
  if not a then
    return say(why, vim.log.levels.WARN)
  end
  say("alert set for when " .. words(a))
end

-- Ask for a price to be told about. `preset` (the price at the crosshair) fills the prompt in.
function M.ask(sym, preset)
  with_price(sym, function(now)
    vim.ui.input({
      prompt = ("Alert for %s (now %s), a price or +5%%: "):format(label(sym), fmt.price(now)),
      default = preset and fmt.plain(preset) or nil,
    }, function(text)
      vim.cmd "redraw" -- the prompt goes before the answer shows, or both together stop at "Press ENTER"
      if text and vim.trim(text) ~= "" then
        add(sym, text, now)
      end
    end)
  end)
end

-- All waiting alerts; choosing one removes it.
function M.list()
  local list = alerts.waiting()
  if #list == 0 then
    return say "no price alerts. Press a on a symbol, or :Ticker alert NVDA 190"
  end
  local store = require "ticker.store"
  vim.ui.select(list, {
    prompt = "Price alerts (choose one to remove it)",
    kind = "ticker_alert",
    format_item = function(a)
      local q = store.running() and store.quotes[a.sym]
      return words(a) .. (q and (" (now %s)"):format(fmt.price(q.price, a.price)) or "")
    end,
  }, function(a)
    vim.cmd "redraw"
    if not a then
      return
    end
    local ok, why = alerts.remove(a)
    if ok then
      say("removed the alert for when " .. words(a))
    elseif why then
      say(why, vim.log.levels.ERROR)
    end
  end)
end

-- The watchlists' symbols, for completion: stocks, then crypto without its "/USD".
function M.symbols()
  local out = {}
  for _, list in ipairs { cfg.options.stocks, cfg.options.provider ~= "sim" and cfg.options.crypto or {} } do
    for _, entry in ipairs(list) do
      local sym = type(entry) == "table" and entry[1] or entry
      if type(sym) == "string" then
        out[#out + 1] = label(sym:upper())
      end
    end
  end
  return out
end

-- The symbol someone typed: "nvda" is NVDA, and "btc" is BTC/USD when crypto has it and stocks don't.
local function resolve(text)
  local sym = require("ticker.store").clean_sym(text)
  if not sym or sym:find("/", 1, true) then
    return sym
  end
  for _, list in ipairs { cfg.options.stocks, cfg.options.crypto } do
    for _, entry in ipairs(list) do
      local s = type(entry) == "table" and entry[1] or entry
      if type(s) == "string" and label(s:upper()) == sym then
        return s:upper()
      end
    end
  end
  return sym
end

-- :Ticker alert             ask for the symbol selected in the open view
-- :Ticker alert NVDA        ask for NVDA
-- :Ticker alert NVDA 190    set it
function M.command(args)
  if not args[1] then
    local store, S = require "ticker.store", require "ticker.state"
    if not (store.running() and store.quotes[S.sym]) then
      return say "which symbol? For example :Ticker alert NVDA 190"
    end
    return M.ask(S.sym)
  end
  local sym = resolve(args[1])
  if not sym then
    return say(("%q isn't a symbol"):format(args[1]), vim.log.levels.WARN)
  end
  if not args[2] then
    return M.ask(sym)
  end
  with_price(sym, function(now)
    add(sym, table.concat(vim.list_slice(args, 2), " "), now)
  end)
end

---------------------------------------------------------------- drawing

-- The bell for `sym`: quiet while its alerts wait, ringing and bright once one has fired, until you look at it.
-- Returns its text (an icon and a space, or a sign where icons are off) and colour; nil when it has no alerts.
function M.bell(sym)
  if require("ticker.store").mode == "locked" then
    return nil
  end
  local waiting, fired = alerts.of(sym)
  if #waiting == 0 and not fired then
    return nil
  end
  local P = require("ticker.ui.draw").palette()
  local icon = require("ticker.ui.hints").icon(fired and "reached" or "alert")
  return icon or (fired and "! " or "• "), fired and P.warn or P.dim
end

-- `sym`'s alerts in words, for beside its name: what fired ("rose to 190.12 · 14:32") or what waits ("190.00,
-- 180.00"), nearest first, as much as fits `width`. Returns chunks, empty when it has none or nothing fits.
function M.note(sym, width)
  local bell, color = M.bell(sym)
  if not bell then
    return {}
  end
  local draw = require "ticker.ui.draw"
  local P, hl = draw.palette(), draw.hl
  local waiting, fired = alerts.of(sym)
  local texts
  if fired then
    local at = fmt.price(fired.at, fired.price)
    local when = alerts.when(fired)
    texts = {
      ("%s %s · %s"):format(fired.dir == "above" and "rose to" or "fell to", at, when),
      ("%s · %s"):format(at, when),
      at,
    }
  else
    local q = require("ticker.store").quotes[sym]
    if q then
      table.sort(waiting, function(a, b)
        return math.abs(a.price - q.price) < math.abs(b.price - q.price)
      end)
    end
    local prices = vim.tbl_map(function(a)
      return fmt.price(a.price)
    end, waiting)
    texts = { table.concat(prices, ", "), #prices > 1 and ("%s +%d"):format(prices[1], #prices - 1) or prices[1] }
  end
  texts[#texts + 1] = ""
  for _, text in ipairs(texts) do
    local s = text == "" and vim.trim(bell) or bell .. text
    if draw.strw(s) <= width then
      return { { text == "" and s or bell, hl(color) }, { text, hl(fired and P.warn or P.dim) } }
    end
  end
  return {}
end

-- the prices of `sym`'s waiting alerts, for the chart's lines
function M.prices(sym)
  return vim.tbl_map(function(a)
    return a.price
  end, (alerts.of(sym)))
end

return M
