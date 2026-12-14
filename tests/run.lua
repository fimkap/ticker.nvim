-- Headless tests: nvim --headless --clean -c "luafile tests/run.lua" -c "cq!"     (the cq! is for a script error)
-- Not with -l: there, a larger 'columns' or 'lines' doesn't resize Neovim's screen buffer, so a :redraw draws past its
-- end and Neovim crashes now and then (seen in 0.12.5).
-- Set XDG_DATA_HOME and XDG_CACHE_HOME to a temporary folder so tests never touch your real keys or cache
-- (tests/run.sh does this).
local env = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/env.lua")
package.path = env.root .. "/tests/?.lua;" .. package.path

local api = vim.api
local passed, failed = 0, {}

local function check(name, cond, detail)
  if cond then
    passed = passed + 1
  else
    failed[#failed + 1] = name .. (detail and (": " .. tostring(detail)) or "")
  end
end

local function eq(name, got, want)
  check(name, got == want, ("got %s, want %s"):format(vim.inspect(got), vim.inspect(want)))
end

---------------------------------------------------------------- time

local time = require "ticker.time"
eq("parse Z", time.parse "2026-12-01T05:00:00Z", time.utc(2026, 12, 1, 5, 0, 0))
eq("parse nanoseconds", time.parse "2026-11-30T23:49:23.402914211Z", time.utc(2026, 11, 30, 23, 49, 23))
eq("parse offset", time.parse "2025-06-24T16:00:00-04:00", time.utc(2025, 6, 24, 20, 0, 0))
eq("parse junk", time.parse "yesterday", nil)
eq("utc epoch", time.utc(1970, 1, 1), 0)
eq("utc leap day", time.utc(2024, 2, 29) - time.utc(2024, 2, 28), 86400)

-- DST in 2026: starts Sunday March 8 at 7:00 UTC, ends Sunday November 1 at 6:00 UTC
eq("EST before DST", time.ny_offset(time.utc(2026, 3, 8, 6, 59)), -5 * 3600)
eq("EDT after DST", time.ny_offset(time.utc(2026, 3, 8, 7, 0)), -4 * 3600)
eq("EDT before end", time.ny_offset(time.utc(2026, 11, 1, 5, 59)), -4 * 3600)
eq("EST after end", time.ny_offset(time.utc(2026, 11, 1, 6, 0)), -5 * 3600)

local open, close, wd = time.session(time.utc(2026, 12, 1, 18, 0)) -- Tuesday 13:00 New York
eq("session open (EST)", open, time.utc(2026, 12, 1, 14, 30))
eq("session close (EST)", close, time.utc(2026, 12, 1, 21, 0))
eq("session weekday", wd, 2)
open = time.session(time.utc(2026, 7, 1, 18, 0))
eq("session open (EDT)", open, time.utc(2026, 7, 1, 13, 30))
-- 1:00 UTC on Dec 2 is still Dec 1 in New York
eq("session by New York date", (time.session(time.utc(2026, 12, 2, 1, 0))), time.utc(2026, 12, 1, 14, 30))

eq("label hm ny", time.fmt(time.utc(2026, 12, 1, 14, 35), "hm", true), "9:35")
eq("label md_y ny", time.fmt(time.utc(2026, 12, 1, 14, 35), "md_y", true), "Dec 1, 2026")
eq("label wd ny", time.fmt(time.utc(2026, 12, 1, 14, 35), "wd", true), "Tue")

---------------------------------------------------------------- formatting

local fmt = require "ticker.format"
eq("price thousands", fmt.price(59660.7), "59,660.70")
eq("price small", fmt.price(0.05929), "0.0593")
eq("price tiny", fmt.price(0.00000365), "0.000004")
eq("price negative", fmt.price(-1.2), "−1.20")
eq("change like price", fmt.change(-0.0018, 0.0593), "−0.0018")
eq("pct", fmt.pct(3.114), "+3.11%")
eq("big", fmt.big(182e6), "182.00M")
eq("plain", fmt.plain(59660.7), "59660.70")

---------------------------------------------------------------- http

local http = require "ticker.http"
eq("encode keeps symbols", http.encode "BTC/USD,ETH/USD", "BTC/USD,ETH/USD")
eq("encode token", http.encode "ab+c/d==", "ab%2Bc/d%3D%3D")
eq("clean strips escapes", http.clean "a\27[31mb\nc", "a [31mb c")

---------------------------------------------------------------- alpaca parsing

local alpaca = require "ticker.providers.alpaca"
local stock_body = {
  AAPL = {
    latestTrade = { p = 231.1, t = "2026-12-01T15:00:00.123Z" },
    dailyBar = { o = 229, h = 232, l = 228.5, c = 231, v = 1234567, t = "2026-12-01T05:00:00Z" },
    prevDailyBar = { c = 228.4, t = "2026-11-30T05:00:00Z" },
    minuteBar = { c = 231.05, t = "2026-12-01T14:59:00Z" },
  },
  NOPE = "garbage",
}
local q = alpaca.parse_snapshots(stock_body, { "AAPL", "NOPE", "MISSING" }, false)
eq("stock price", q.AAPL and q.AAPL.price, 231.1)
eq("stock prev close", q.AAPL and q.AAPL.prev_close, 228.4)
eq("stock day_t", q.AAPL and q.AAPL.day_t, time.utc(2026, 12, 1, 5, 0, 0))
eq("stock bad entry skipped", q.NOPE, nil)
eq("stock missing skipped", q.MISSING, nil)

local crypto_body = {
  snapshots = {
    ["BTC/USD"] = { latestTrade = { p = 59660.7, t = "2026-11-30T23:49:23Z" }, prevDailyBar = { c = 59946.29 } },
  },
}
local cq = alpaca.parse_snapshots(crypto_body, { "BTC/USD" }, true)
eq("crypto price", cq["BTC/USD"] and cq["BTC/USD"].price, 59660.7)
eq("crypto under snapshots", next(alpaca.parse_snapshots(crypto_body, { "BTC/USD" }, false)), nil)

eq("midpoint", alpaca.midpoint { bp = 100, ap = 101 }, 100.5)
eq("midpoint needs both sides", alpaca.midpoint { bp = 100 }, nil)
eq("midpoint rejects a zero bid", alpaca.midpoint { bp = 0, ap = 101 }, nil)
eq("midpoint rejects a crossed quote", alpaca.midpoint { bp = 102, ap = 101 }, nil)
eq("midpoint rejects a wide spread", alpaca.midpoint { bp = 90, ap = 110 }, nil)
local eth_body = {
  snapshots = {
    ["ETH/USD"] = {
      latestTrade = { p = 1708.5, t = "2026-12-01T12:00:00Z" },
      latestQuote = { bp = 1706.89, ap = 1707.5, t = "2026-12-01T12:04:00Z" },
    },
  },
}
local eth = alpaca.parse_snapshots(eth_body, { "ETH/USD" }, true)["ETH/USD"]
eq("parse keeps the last trade as the price", eth and eth.price, 1708.5)
eq("parse adds the midpoint", eth and eth.mid, (1706.89 + 1707.5) / 2)
eq("parse keeps the trade time", eth and eth.t, time.utc(2026, 12, 1, 12, 0, 0))
eq("no quote, no midpoint", cq["BTC/USD"] and cq["BTC/USD"].mid, nil)

---------------------------------------------------------------- alpaca names

do
  -- stylua: ignore
  local cases = {
    { "MongoDB, Inc. Class A Common Stock", "MongoDB" },
    { "NVIDIA Corporation Common Stock", "NVIDIA" },
    { "Amazon.com, Inc. Common Stock", "Amazon.com" },
    { "Taiwan Semiconductor Manufacturing Company Ltd.", "Taiwan Semiconductor Manufacturing" },
    { "Alibaba Group Holding Limited American Depositary Shares each representing eight Ordinary share",
      "Alibaba Group Holding" },
    { "Invesco QQQ Trust, Series 1", "Invesco QQQ Trust" },
    { "Coca-Cola Company (The) Common Stock", "Coca-Cola" },
    { "The Walt Disney Company Common Stock", "Walt Disney" },
    { "Berkshire Hathaway Inc. Class B", "Berkshire Hathaway" },
    { "First Class Inc.", "First Class" },
    { "SPDR S&P 500 ETF Trust", "SPDR S&P 500 ETF Trust" },
    { "Anthropic, PBC Class A Common Stock", "Anthropic" },
    { "Oracle Corp", "Oracle" },
    { "BERKSHIRE HATHAWAY Class B", "Berkshire Hathaway" },
    { "BANK OF AMERICA CORP", "Bank of America" },
    { "NVIDIA", "NVIDIA" },
    { "", nil },
  }
  for _, c in ipairs(cases) do
    eq("short name: " .. c[1], alpaca.short_name(c[1]), c[2])
  end
  eq("no name, no short name", alpaca.short_name(nil), nil)
  check("no escapes from a name", not alpaca.short_name("Evil\27]0;x\7 Inc."):find("[%c]"))

  -- the asset lookup: which host a key asks, and what each answer means
  local real_get, hosts, answers, got = http.get, {}, {}, nil
  http.get = function(url, _, cb)
    local host = url:match "^https://([^/]+)"
    hosts[#hosts + 1] = host
    local a = answers[host]
    cb(a.err, a.body)
  end
  local function ask(p, sym)
    hosts, got = {}, nil
    p:asset(sym, function(err, asset)
      got = { err = err, asset = asset }
    end)
    return table.concat(hosts, ",")
  end
  local paper, live = "paper-api.alpaca.markets", "api.alpaca.markets"

  answers = { [paper] = { body = { name = "MongoDB, Inc. Class A Common Stock" } } }
  eq("a paper key asks the paper host", ask(alpaca.new("stocks", { id = "PKTEST", secret = "s" }), "MDB"), paper)
  eq("and gets the short name", got.asset and got.asset.name, "MongoDB")

  answers = { [live] = { err = { kind = "http", status = 404 } } }
  eq("a live key asks the live host", ask(alpaca.new("stocks", { id = "AKTEST", secret = "s" }), "ANT"), live)
  check("an unlisted symbol is an answer, not an error", got.err == nil and got.asset == false, vim.inspect(got))

  local p = alpaca.new("stocks", { id = "OTHER", secret = "s" })
  answers = {
    [paper] = { err = { kind = "auth", status = 403 } },
    [live] = { body = { name = "Oracle Corporation" } },
  }
  eq("a rejected key tries the other host", ask(p, "ORCL"), paper .. "," .. live)
  eq("which answers", got.asset and got.asset.name, "Oracle")
  eq("and is remembered", ask(p, "ORCL"), live)
  answers[live] = { err = { kind = "net", msg = "timeout" } }
  ask(p, "ORCL")
  eq("other failures are errors", got.err and got.err.kind, "net")
  answers[live] = { body = { symbol = "XYZ" } }
  ask(p, "XYZ")
  check("a listing without a name", got.err == nil and got.asset and got.asset.name == nil, vim.inspect(got))
  http.get = real_get
end

---------------------------------------------------------------- config

local config = require "ticker.config"
local opts = config.setup {}
eq("crypto price defaults to mid", opts.price.crypto, "mid")
eq("stock price defaults to trade", opts.price.stocks, "trade")
eq("crypto refresh default", opts.refresh.crypto, 5)
opts = config.setup { price = "trade" }
eq("one string sets both prices", opts.price.stocks .. "," .. opts.price.crypto, "trade,trade")
opts = config.setup { price = { stocks = "mid" } }
eq("price merges per kind", opts.price.stocks .. "," .. opts.price.crypto, "mid,mid")
local warned
local real_notify = vim.notify
vim.notify = function(msg)
  warned = msg
end
opts = config.setup { price = { crypto = "bid" }, refresh = { crypto = 1 } }
vim.notify = real_notify
eq("a bad price falls back", opts.price.crypto, "mid")
check("a bad price warns", warned and warned:find("price.crypto", 1, true) ~= nil, warned)
eq("crypto refresh has a floor", opts.refresh.crypto, 5)

-- your own colours over the theme's
eq("no colours by default", next(config.setup({}).colors), nil)
local warnings = {}
vim.notify = function(msg)
  warnings[#warnings + 1] = msg
end
opts = config.setup { colors = { up = "#26A69A", down = "TickerTestDown", accent = "#abc", gold = "#ffd700" } }
vim.notify = real_notify
eq("a hex colour is kept", opts.colors.up, "#26a69a")
eq("a highlight group is kept", opts.colors.down, "TickerTestDown")
eq("a short hex is dropped", opts.colors.accent, nil)
eq("an unknown colour is dropped", opts.colors.gold, nil)
check(
  "bad colours warn",
  #warnings == 2
    and table.concat(warnings, "\n"):find("colors.accent", 1, true)
    and table.concat(warnings, "\n"):find("colors.gold", 1, true),
  table.concat(warnings, "\n")
)
do
  vim.api.nvim_set_hl(0, "TickerTestDown", { fg = 0xef5350 })
  local draw = require "ticker.ui.draw"
  config.setup {}
  local theme = vim.deepcopy(draw.set_palette())
  config.setup { colors = { up = "#26a69a", down = "TickerTestDown" } }
  local pal = draw.set_palette()
  eq("the palette takes a hex colour", pal.up, "#26a69a")
  eq("the palette takes a group's colour", pal.down, "#ef5350")
  eq("unset colours follow the theme", pal.accent, theme.accent)
  config.setup { colors = { up = "NoSuchGroup" } }
  eq("a group without a colour keeps the theme's", draw.set_palette().up, theme.up)
  config.setup {}
  draw.set_palette()
end

-- three New York days of 30-minute bars with pre-market and after-hours, keep the last session's regular hours
local bars = { t = {}, c = {} }
for day = 0, 2 do
  for half = 0, 47 do
    local t = time.utc(2026, 11, 30 + day, 5, 0) + half * 1800 -- from New York midnight (EST)
    bars.t[#bars.t + 1], bars.c[#bars.c + 1] = t, day * 100 + half
  end
end
local last = alpaca.trim(bars, { step = 1800, session = "last" })
eq("trim last: 13 regular bars", #last.t, 13)
eq("trim last: first at 9:30", last.t[1], time.utc(2026, 12, 2, 14, 30))
eq("trim last: session open", last.session and last.session[1], time.utc(2026, 12, 2, 14, 30))
local two = alpaca.trim(bars, { step = 1800, session = 2 })
eq("trim 2 sessions", #two.t, 26)
local hourly = alpaca.trim(bars, { step = 3600, session = "all" })
eq("trim hourly keeps 9:00", hourly.t[1], time.utc(2026, 11, 30, 14, 0))
eq("trim none for daily", alpaca.trim(bars, { step = 86400 }), bars)

---------------------------------------------------------------- keys

local keys = require "ticker.keys"
local saved_env =
  { vim.env.TICKER_ALPACA_KEY_ID, vim.env.TICKER_ALPACA_SECRET, vim.env.APCA_API_KEY_ID, vim.env.APCA_API_SECRET_KEY }
vim.env.TICKER_ALPACA_KEY_ID, vim.env.TICKER_ALPACA_SECRET, vim.env.APCA_API_KEY_ID, vim.env.APCA_API_SECRET_KEY =
  nil, nil, nil, nil
local data_home = vim.fn.stdpath "data"
check("tests use a temporary data folder", data_home:find("ticker-test", 1, true), data_home)
if data_home:find("ticker-test", 1, true) then
  local real_keychain = vim.system
  keys.reset()
  local path = keys.save_alpaca("ID123", "SECRET456")
  local st = vim.uv.fs_stat(path)
  eq("credentials file mode 600", st and st.mode % 512, 384)
  -- the Keychain is checked before the file; skip it here
  local creds, source = keys.alpaca()
  check("credentials from file or keychain", creds ~= nil, source)
  vim.uv.fs_chmod(path, 420) -- 0644
  keys.reset()
  local c2, _, problem = keys.alpaca()
  check("world-readable file refused", source ~= "credentials file" or (c2 == nil and problem ~= nil), problem)
  -- Windows has no permission bits: libuv reports every file there as readable by all, as this 0644 file is
  local real_has = vim.fn.has
  vim.fn.has = function(feature)
    if feature == "win32" or feature == "mac" then
      return feature == "win32" and 1 or 0
    end
    return real_has(feature)
  end
  keys.reset()
  local c3, s3, p3 = keys.alpaca()
  vim.fn.has = real_has
  eq("on Windows the saved key is read whatever the mode bits say", c3 and c3.id, "ID123")
  eq("from the credentials file", s3, "credentials file")
  check("with no problem reported", p3 == nil, p3)
  vim.uv.fs_chmod(path, 384)
  check("forget removes the file", keys.forget_alpaca())
  vim.system = real_keychain
end
vim.env.TICKER_ALPACA_KEY_ID, vim.env.TICKER_ALPACA_SECRET = "envid", "envsecret"
keys.reset()
local ec, esrc = keys.alpaca()
eq("env key wins", ec and ec.id, "envid")
eq("env source", esrc, "environment")
vim.env.TICKER_ALPACA_KEY_ID, vim.env.TICKER_ALPACA_SECRET, vim.env.APCA_API_KEY_ID, vim.env.APCA_API_SECRET_KEY =
  unpack(saved_env)
keys.reset()

---------------------------------------------------------------- kitty protocol

local kitty = require "ticker.kitty"
eq("placeholder cell 0,0", kitty.cell(0, 0), "\244\142\187\174\204\133\204\133")
eq("placeholder cell 1,2", kitty.cell(1, 2), kitty.utf8(0x10EEEE) .. kitty.utf8(0x030D) .. kitty.utf8(0x030E))
eq("placeholder is one cell wide", vim.fn.strwidth(kitty.cell(5, 7)), 1)
eq("297 addressable cells", kitty.MAX_CELLS, 297)
eq("UI terminal on macOS", kitty.tty_name "ttys005\n", "/dev/ttys005")
eq("UI terminal on Linux", kitty.tty_name " pts/3", "/dev/pts/3")
eq("no terminal", kitty.tty_name "??", nil)
eq("only device names", kitty.tty_name "../etc/passwd", nil)

do
  -- cell size: Ghostty reports the space left over at the right and bottom as part of the terminal (180×50 cells of
  -- 16×37 px, with 7 and 30 px to spare); Kitty reports just the grid
  local function same(name, got, want)
    check(name, vim.deep_equal(got, want), ("got %s, want %s"):format(vim.inspect(got), vim.inspect(want)))
  end
  same("cell size with spare space", { kitty.cell_from_winsize(180, 50, 180 * 16 + 7, 50 * 37 + 30) }, { 16, 37 })
  same("cell size in Kitty", { kitty.cell_from_winsize(180, 45, 180 * 29, 45 * 58, true) }, { 29, 58 })
  eq("no cell size from Ghostty's 1×1 px placeholder size", kitty.cell_from_winsize(80, 24, 1, 1), nil)
  local wrong, inexact = {}, {}
  for cw = 6, 30, 3 do
    for ch = 12, 60, 4 do
      for _, grid in ipairs { { 40, 12 }, { 100, 30 }, { 180, 50 } } do
        for _, lx in ipairs { 0, cw - 1 } do
          for _, ly in ipairs { 0, math.floor(ch / 2), ch - 1 } do
            local cols, rows = grid[1], grid[2]
            local w, h = kitty.cell_from_winsize(cols, rows, cols * cw + lx, rows * ch + ly)
            local case = ("%d×%d px in %d×%d, %d/%d spare: %s×%s"):format(cw, ch, cols, rows, lx, ly, w, h)
            if not (w and w >= cw and h <= ch and w * ch >= h * cw) then
              wrong[#wrong + 1] = case
            elseif ch <= rows + 1 and lx < cols and (w ~= cw or h ~= ch) then
              inexact[#inexact + 1] = case
            end
          end
        end
      end
    end
  end
  same("cell size never too narrow, too tall, or narrower for its height", wrong, {})
  same("cell size exact when cells are no taller than there are rows", inexact, {})

  -- whole pixels per cell, also when a big view is scaled down, and never narrower for their height than the cells
  local images = require "ticker.ui.images"
  local real_cell_size = kitty.cell_size
  local function pixels_for(cw, ch, cols, rows)
    kitty.cell_size = function()
      return cw, ch
    end
    local w, h = images.pixels(cols, rows)
    kitty.cell_size = real_cell_size
    return w, h
  end
  same("image pixels: the cells' own", { pixels_for(16, 37, 86, 8) }, { 86 * 16, 8 * 37 })
  local sw, sh = pixels_for(40, 80, 98, 10)
  check("image pixels: scaled down under the cap", sw <= 2400 and sh < 800, sw .. "×" .. sh)
  check("image pixels: whole pixels per cell when scaled", sw % 98 == 0 and sh % 10 == 0, sw .. "×" .. sh)
  check("image pixels: scaled cells keep their width for their height", sw / 98 * 80 >= sh / 10 * 40, sw .. "×" .. sh)

  -- The crosshair strip lined up with the chart under it, as a terminal shows them: each image fitted into its cells
  -- keeping its proportions, and centred. A chart 86×8 cells, a strip of 3 columns near its left edge.
  local function seam(cw, ch, W, H)
    local C, R, c0, n = 86, 8, 5, 3
    local function fit(iw, ih, bw, bh, x, y)
      local s = math.min(bw / iw, bh / ih)
      return (bw - iw * s) / 2 + x * s, (bh - ih * s) / 2 + y * s
    end
    local pw, worst = W / C, 0
    for _, y in ipairs { 0, H } do
      for _, u in ipairs { 0, n * pw } do
        local cx, cy = fit(W, H, C * cw, R * ch, (c0 - 1) * pw + u, y)
        local sx, sy = fit(n * pw, H, n * cw, R * ch, u, y)
        worst = math.max(worst, math.abs(cx - sx - (c0 - 1) * cw), math.abs(cy - sy))
      end
    end
    return worst
  end
  local function seam_in(cw, ch, cols, rows, lx, ly)
    local w, h = kitty.cell_from_winsize(cols, rows, cols * cw + lx, rows * ch + ly)
    return seam(cw, ch, pixels_for(w, h, 86, 8))
  end
  local plain = seam(16, 37, 86 * (180 * 16 + 7) / 180, 8 * (50 * 37 + 30) / 50)
  check("a plain division of Ghostty's size misaligns the strip", plain > 4, plain)
  check("the strip lines up in Ghostty", seam_in(16, 37, 180, 50, 7, 30) < 0.01, seam_in(16, 37, 180, 50, 7, 30))
  check("and with tall cells and few rows", seam_in(29, 58, 100, 40, 0, 0) < 0.01, seam_in(29, 58, 100, 40, 0, 0))
  check("and with no spare space", seam_in(16, 37, 180, 50, 0, 0) < 0.01, seam_in(16, 37, 180, 50, 0, 0))
end

kitty.sent = {}
local rgba = string.rep("\255\0\0\255", 64 * 64)
kitty.transmit(kitty.id(1), rgba, 64, 64, 8, 4)
local wire = table.concat(kitty.sent)
check("transmit deletes the old image first", wire:find("^\27_Ga=d,d=I,i=" .. kitty.id(1)), wire:sub(1, 40))
check(
  "transmit creates a virtual placement",
  wire:find("a=T,U=1,q=2,f=32,s=64,v=64,i=" .. kitty.id(1) .. ",c=8,r=4", 1, true)
)
check("transmit compresses", wire:find(",o=z", 1, true))
check("transmit ends the last chunk", wire:find "m=0;[^\27]*\27\\$")
local big = {}
math.randomseed(7)
for i = 1, 300 * 300 do
  big[i] = string.char(math.random(0, 255), math.random(0, 255), math.random(0, 255), 255) -- incompressible
end
kitty.sent = {}
kitty.transmit(kitty.id(2), table.concat(big), 300, 300, 30, 10)
local chunks = select(2, table.concat(kitty.sent):gsub("\27_G", ""))
check("large images go in chunks", chunks > 3, chunks)
for _, part in ipairs(vim.split(table.concat(kitty.sent), "\27\\", { plain = true })) do
  local payload = part:match ";(.*)$"
  if payload and #payload > 4096 then
    check("chunk size ≤ 4096", false, #payload)
  end
end
kitty.sent = nil

---------------------------------------------------------------- raster

local raster = require "ticker.raster"
local vals = {}
for i = 1, 40 do
  vals[i] = 100 + math.sin(i / 4) * 5
end
local img = raster.area {
  vals = vals,
  n = 30,
  cols = 40,
  ref = 100,
  bot = 90,
  top = 110,
  w = 400,
  h = 120,
  color = "#40c080",
  rule = "#555555",
  dot = true,
}
eq("raster size", #img, 400 * 120 * 4)
local function alpha(x, y)
  return img:byte((y * 400 + x) * 4 + 4)
end
check("raster fills the bottom-left", alpha(5, 118) > 0)
check("raster leaves the future empty", alpha(390, 118) == 0)
check("raster top-left is empty", alpha(5, 1) == 0)

-- a small chart: green above the reference line, red below, each filled towards the line
local small = raster.area {
  vals = { 100, 104, 104, 96, 96, 100 },
  n = 6,
  cols = 6,
  ref = 100,
  bot = 94,
  top = 106,
  w = 120,
  h = 60,
  color = "#00ff00",
  down = "#ff0000",
  split = true,
  rule = "#555555",
  lw = 2,
}
local function pixel(rgba, w, x, y)
  local i = (y * w + x) * 4
  return { rgba:byte(i + 1, i + 4) }
end
-- the reference line is at y 30; column 2 (x 20–40) is at 104 (y 10), column 4 (x 60–80) at 96 (y 50)
local above, below = pixel(small, 120, 30, 26), pixel(small, 120, 70, 34)
check("small chart: green fill above the line", above[2] == 255 and above[1] == 0 and above[4] > 0, vim.inspect(above))
check("small chart: red fill below the line", below[1] == 255 and below[2] == 0 and below[4] > 0, vim.inspect(below))
eq("small chart: nothing on the far side of the line", pixel(small, 120, 30, 50)[4], 0)
local line_up, line_down = pixel(small, 120, 30, 10), pixel(small, 120, 70, 50)
check("small chart: the line is green above", line_up[2] == 255 and line_up[4] == 255, vim.inspect(line_up))
check("small chart: the line is red below", line_down[1] == 255 and line_down[4] == 255, vim.inspect(line_down))

-- an alert: a dashed line across the chart, over the fill too
local marked = raster.area {
  vals = { 100, 104, 104, 104 },
  n = 4,
  cols = 4,
  bot = 90,
  top = 110,
  w = 80,
  h = 40,
  color = "#00ff00",
  rule = "#555555",
  marks = { 108, 95, 200 },
  mark = "#ff0000",
}
check("an alert's line above the curve", pixel(marked, 80, 4, 4)[1] == 255, vim.inspect(pixel(marked, 80, 4, 4)))
eq("is dashed", pixel(marked, 80, 14, 4)[4], 0)
check("one below it crosses the fill", pixel(marked, 80, 44, 30)[1] > 150, vim.inspect(pixel(marked, 80, 44, 30)))

-- the crosshair: a strip of the chart with a dotted line and a ringed dot
local strip = raster.crosshair {
  src = img,
  w = 400,
  h = 120,
  x0 = 100,
  x1 = 130,
  x = 115.5,
  y = 60,
  color = "#ff0000",
  hair = "#ffffff",
  bg = "#000000",
  lw = 2,
}
eq("crosshair strip size", #strip, 30 * 120 * 4)
local dot, ring = pixel(strip, 30, 15, 60), pixel(strip, 30, 15, 65)
check("crosshair dot", dot[1] == 255 and dot[2] == 0 and dot[4] == 255, vim.inspect(dot))
check("crosshair ring is the background", ring[1] == 0 and ring[2] == 0 and ring[4] == 255, vim.inspect(ring))
check("crosshair line is dotted", pixel(strip, 30, 15, 0)[4] > 200 and pixel(strip, 30, 15, 2)[4] == 0)
eq(
  "crosshair strip copies the chart",
  table.concat(pixel(strip, 30, 0, 118), ","),
  table.concat({ img:byte((118 * 400 + 100) * 4 + 1, (118 * 400 + 100) * 4 + 4) }, ",")
)

---------------------------------------------------------------- glyphs

local glyphs = require "ticker.glyphs"
check(
  "glyphs for a price",
  (function()
    for ch in ("0123456789.,-USD"):gmatch "." do
      if not glyphs.glyphs[ch] then
        return false
      end
    end
    return true
  end)()
)
-- the filler's coverage adds up to the shape's exact area: "-" is a 320×70 rectangle in font units
local dash = raster.glyph("-", 100)
local ink = 0
for i = 0, dash.w * dash.h - 1 do
  ink = ink + dash.cov[i]
end
check("filled area is exact", math.abs(ink - 32 * 7) < 0.05, ink)
local zero = raster.glyph("0", 80)
eq("glyph corners are empty", zero.cov[0], 0)
local zink, full = 0, 0
for i = 0, zero.w * zero.h - 1 do
  zink = zink + zero.cov[i]
  full = math.max(full, zero.cov[i])
end
check("a 0 is a ring, not a blob", zink < 0.5 * zero.w * zero.h and full == 1, zink)
local text = raster.text { w = 60, h = 40, glyphs = { { ch = "7", x = 4, y = 34, em = 40, color = "#ff0000" } } }
eq("text image size", #text, 60 * 40 * 4)

---------------------------------------------------------------- views with simulated data

vim.o.columns, vim.o.lines = 140, 50
vim.cmd "enew"
api.nvim_win_set_height(0, vim.o.lines - 2)
local ticker = require "ticker"
ticker.setup { provider = "sim", renderer = "blocks" }
local store, S = require "ticker.store", require "ticker.state"

local guicursor = vim.o.guicursor
ticker.open()
vim.wait(3000, function()
  return store.bars.SPY and store.bars.SPY["1D"] and store.quotes.SPY ~= nil
end, 20)
check("board opens", S.board.win and api.nvim_win_is_valid(S.board.win))
local full_board_height = api.nvim_win_get_height(S.board.win) -- the locked board must match it
eq("no terminal cursor in the board", vim.o.guicursor, require("ticker.ui.cursor").HIDDEN)
eq("a hidden cursor", api.nvim_get_hl(0, { name = "TickerHiddenCursor" }).blend, 100)
check("board has 12 cards", #store.list == 12, #store.list)
check("board chart sized", S.board.H >= 4 and S.board.cw > 40, S.board.H)
local v = store.view(S.sym, S.period, S.board.cw)
check("1D view fills the session", v and v.n == S.board.cw, v and v.n)
check("view ends at the live price", v and v.vals[v.n] == store.quotes[S.sym].price)

local function texts(buf, ns)
  local out = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local s = {}
    for _, c in ipairs(m[4].virt_text or {}) do
      s[#s + 1] = c[1]
    end
    out[m[2] + 1] = table.concat(s)
  end
  return out
end

-- placeholder cells per image id
local PLACEHOLDER = kitty.utf8(0x10EEEE)
local function image_cells(buf, ns)
  local count = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    for _, c in ipairs(m[4].virt_text or {}) do
      local n = select(2, c[1]:gsub(PLACEHOLDER, ""))
      if n > 0 then
        local group = type(c[2]) == "table" and c[2][#c[2]] or c[2]
        local id = api.nvim_get_hl(0, { name = group, link = false }).fg
        count[id] = (count[id] or 0) + n
      end
    end
  end
  return count
end

local function transmits()
  return select(2, table.concat(kitty.sent):gsub("a=T,", ""))
end

local rows = texts(S.board.buf, S.board.ns)
check("header shows the name", rows[1] and rows[1]:find("S&P 500", 1, true), rows[1])
check("footer names the source", rows[#rows] and rows[#rows]:find("simulated data", 1, true), rows[#rows])
check("header is the name and symbol", rows[1] and rows[1]:find("S&P 500  SPY", 1, true), rows[1])
eq("no info line under the name", rows[2], "")
check(
  "change line under the price",
  rows[6] and (rows[6]:find("%) ↑ today", 1, true) or rows[6]:find("%) ↓ today", 1, true)),
  rows[6]
)

-- key hints: hidden behind the help button until ? is pressed
local hints = require "ticker.ui.hints"
check("hints start hidden", not rows[#rows]:find("period", 1, true), rows[#rows])
check("help button shown", rows[#rows]:find(kitty.utf8(0xF0625), 1, true), rows[#rows])
api.nvim_feedkeys("?", "x", false)
rows = texts(S.board.buf, S.board.ns)
check("? shows the hints", hints.shown() and rows[#rows]:find("1-6 period", 1, true), rows[#rows])
check("the ribbon ends with close", rows[#rows]:find("q close", 1, true), rows[#rows])
check("the hints take the source's place", not rows[#rows]:find("simulated data", 1, true), rows[#rows])
require("ticker.config").options.icons = false
require("volt").redraw(S.board.buf, "footer")
rows = texts(S.board.buf, S.board.ns)
check("icons = false draws no icons", not rows[#rows]:find("\243", 1, true), rows[#rows])
check("icons = false keeps a ? button", rows[#rows]:find("? ", 1, true), rows[#rows])
require("ticker.config").options.icons = true
hints.toggle()
rows = texts(S.board.buf, S.board.ns)
check("hiding the hints brings back the source", rows[#rows]:find("simulated data", 1, true), rows[#rows])
local width_ok = true
for i, line in pairs(rows) do
  if vim.fn.strwidth(line) > S.board.w + 1 then
    width_ok = false
    check("board line " .. i .. " fits", false, vim.fn.strwidth(line))
  end
end
check("board lines fit the width", width_ok)

-- the price: block digits three rows tall with the unit beside the last, bold text when there is no room
local price = require "ticker.ui.price"
local pl = price.lines { owner = "board", val = 681.2, color = "#ffffff", width = 60, rows = 3, unit = "USD" }
eq("price in blocks: three rows", #pl, 3)
check("price in blocks: the unit on the last row", pl[3][2] and pl[3][2][1] == "  USD", vim.inspect(pl[3]))
pl = price.lines { owner = "board", val = 681.2, color = "#ffffff", width = 8, rows = 3 }
eq("price with no room for blocks: bold text", pl[1][1][1], "681.20")
eq("price with no room for blocks: still three rows", #pl, 3)

-- the dimming behind the board carries a trace of the theme's background, so a theme change gets fresh blends
do
  local normal = api.nvim_get_hl(0, { name = "Normal", link = false })
  local dim_ns = api.nvim_create_namespace "ticker_dim"
  api.nvim_set_hl(0, "Normal", vim.tbl_extend("force", normal, { bg = "#ffffff" }))
  require("ticker.board").restyle()
  eq("the dim follows a light theme", ("#%06x"):format(api.nvim_get_hl(dim_ns, { name = "Normal" }).bg), "#191919")
  api.nvim_set_hl(0, "Normal", vim.tbl_extend("force", normal, { bg = "#20202a" }))
  require("ticker.board").restyle()
  eq("and a dark one", ("#%06x"):format(api.nvim_get_hl(dim_ns, { name = "Normal" }).bg), "#030304")
  api.nvim_set_hl(0, "Normal", normal)
  require("ticker.board").restyle()
end

-- a tick flashes the price green or red
store.flash[S.sym] = "up"
require("volt").redraw(S.board.buf, "quote")
local qmark = api.nvim_buf_get_extmarks(S.board.buf, S.board.ns, { 2, 0 }, { 2, -1 }, { details = true })[1]
local qgroup = qmark and qmark[4].virt_text[1][2]
qgroup = type(qgroup) == "table" and qgroup[#qgroup] or qgroup
eq(
  "a rising tick turns the price green",
  qgroup and api.nvim_get_hl(0, { name = qgroup, link = false }).fg,
  tonumber(require("ticker.ui.draw").palette().up:sub(2), 16)
)
store.flash = {}
require("volt").redraw(S.board.buf, "quote")

-- cards: the symbol, the price, the day's change; a text sparkline beside the price
-- above the 2-line footer: 3 rows of cards with a blank line between them; padded cards have a blank line inside
local first_card = #rows - (S.board.compact and 12 or 17)
check("card shows the symbol", rows[first_card] and rows[first_card]:find("SPY", 1, true), rows[first_card])
check("card shows the price", rows[first_card + 1] and rows[first_card + 1]:find "%d%.%d%d", rows[first_card + 1])
check("card shows the change", rows[first_card + 2] and rows[first_card + 2]:find "%d%%", rows[first_card + 2])

-- the crosshair in text: a dotted column through the whole chart
local B = S.board
B.cursor = 10
require("volt").redraw(B.buf, { "quote", "chart" })
rows = texts(B.buf, B.ns)
local dotted = 0
for r = 8, 7 + B.H do -- the chart rows: after the header (2) and the price (5)
  if (rows[r] or ""):find("┊", 1, true) then
    dotted = dotted + 1
  end
end
check("text crosshair runs through the chart", dotted >= B.H - 1, dotted)
B.cursor = nil

-- pixels: the chart, a small day chart on every card, the price, and the crosshair as a strip of its own
kitty.enabled = function()
  return true
end
local imgs = require "ticker.ui.images"
local function id(name)
  local img = imgs.get(name:match "^%a+", name)
  return img and img.id or -1
end
kitty.sent = {}
require("ticker.board").redraw()
local cells = image_cells(B.buf, B.ns)
eq("board: the chart fills its cells", cells[id "board"], B.H * B.cw)
local card_cells = cells[id "board:mini:SPY"]
check("board: a card's chart is three lines tall", card_cells and card_cells % 3 == 0 and card_cells >= 15, card_cells)
local with_chart = 0
for _, sym in ipairs(store.list) do
  if cells[id("board:mini:" .. sym)] == card_cells then
    with_chart = with_chart + 1
  end
end
eq("board: every card has a chart", with_chart, 12)
local price_cells = cells[id "board:price"]
check("board: the price is an image two rows tall", price_cells and price_cells % 2 == 0, price_cells)
eq("board: nothing else is an image", vim.tbl_count(cells), 14)
eq("board: images sent (chart, cards, price)", transmits(), 14)
pl = price.lines { owner = "board", val = 61172.52, color = "#ffffff", width = 60, rows = 2, unit = "USD" }
check(
  "price in pixels: two rows of placeholders",
  pl[1][1][1]:find(PLACEHOLDER, 1, true) and pl[2][1][1]:find(PLACEHOLDER, 1, true)
)
local wide = select(2, pl[1][1][1]:gsub(PLACEHOLDER, ""))
pl = price.lines { owner = "board", val = 61172.52, color = "#ffffff", width = wide - 1, rows = 2, unit = "USD" }
local narrow = select(2, (pl[1][1] and pl[1][1][1] or ""):gsub(PLACEHOLDER, ""))
check("price in pixels: the unit goes first when space is short", narrow > 0 and narrow < wide, narrow .. " < " .. wide)
pl = price.lines { owner = "board", val = 61172.52, color = "#ffffff", width = 4, rows = 2, unit = "USD" }
eq("price in pixels with no room: bold text", pl[1][1][1], "61,172.52")
require("ticker.board").redraw()
kitty.sent = {}
kitty.sent = {}
require("ticker.board").redraw()
eq("board: nothing re-sent when nothing changed", transmits(), 0)

-- with the cell size read from the terminal, the crosshair is a narrow strip of its own; the price follows it
kitty.cell_size()
kitty.cell_source = "test"
local bv = store.view(S.sym, S.period, B.cw)
B.cursor = 20
require("volt").redraw(B.buf, { "quote", "chart" })
eq("crosshair sends the strip and the price there", transmits(), 2)
cells = image_cells(B.buf, B.ns)
local hair = cells[id "board:hair"]
eq("crosshair: the chart and the strip fill the chart", (hair or 0) + (cells[id "board"] or 0), B.H * B.cw)
check("crosshair strip is a few columns wide", hair and hair / B.H >= 3 and hair / B.H <= 9, hair)
kitty.sent = {}
B.cursor = 21
require("volt").redraw(B.buf, { "quote", "chart" })
eq(
  "moving the crosshair re-sends the strip, and the price if it differs",
  transmits(),
  bv.vals[21] == bv.vals[20] and 1 or 2
)
check("the strip is small", #table.concat(kitty.sent) < 60000, #table.concat(kitty.sent))

-- with a guessed cell size, Kitty could fit a narrow strip differently from the chart: the whole chart is redrawn
kitty.cell_source = nil
kitty.sent = {}
B.cursor = 22
require("volt").redraw(B.buf, { "quote", "chart" })
cells = image_cells(B.buf, B.ns)
eq("guessed cell size: one image covers the whole chart", cells[id "board:hair"], B.H * B.cw)
eq("guessed cell size: the chart itself is hidden", cells[id "board"], nil)
eq("guessed cell size: one chart image sent", transmits(), bv.vals[22] == bv.vals[21] and 1 or 2)
B.cursor = nil
kitty.sent = nil
kitty.enabled = function()
  return false
end
require("ticker.board").redraw()

require("ticker.ui").set_period(4)
vim.wait(500, function()
  return store.bars[S.sym] and store.bars[S.sym]["6M"] ~= nil
end, 20)
check("6M fetched on demand", store.bars[S.sym]["6M"] ~= nil)
require("ticker.ui").select "NVDA"
eq("select", S.sym, "NVDA")
require("ticker.ui").cycle(1)
eq("cycle", S.sym, "AAPL")

ticker.sidebar()
vim.wait(200)
check("sidebar opens", S.side.win and api.nvim_win_is_valid(S.side.win))
check("sidebar does not take focus", api.nvim_get_current_win() == S.board.win)
eq("sidebar width", S.side.W, 34)
check("sidebar has a chart", S.side.H >= 3, S.side.H)
local side = texts(S.side.buf, S.side.ns)
-- rows start after the title and a blank line; AAPL is the fourth symbol
check("sidebar selected row", side[2 + 4] and side[2 + 4]:find("▎AAPL", 1, true), side[6])
for i, line in pairs(side) do
  if vim.fn.strwidth(line) > S.side.W then
    check("sidebar line " .. i .. " fits", false, line)
  end
end
check("both views share the selection", side[18] and side[18]:find("Apple", 1, true), side[18])
check("sidebar name and symbol", side[18] and side[18]:find("Apple  AAPL", 1, true), side[18])

local side_lines = api.nvim_buf_line_count(S.side.buf)
hints.toggle()
vim.wait(500, function()
  return api.nvim_buf_line_count(S.side.buf) ~= side_lines
end, 20)
local foot = table.concat(vim.tbl_values(texts(S.side.buf, S.side.ns)), "\n")
check("sidebar shows the hints", foot:find("j k symbol", 1, true) and foot:find("Esc back", 1, true), foot)
eq("sidebar foot grows by the hint rows", api.nvim_buf_line_count(S.side.buf) - side_lines, 6)
hints.toggle()
vim.wait(500, function()
  return api.nvim_buf_line_count(S.side.buf) == side_lines
end, 20)
eq("sidebar foot shrinks back", api.nvim_buf_line_count(S.side.buf), side_lines)
side = texts(S.side.buf, S.side.ns)

-- pixels: the chart rows become placeholders and an image is sent
kitty.enabled = function()
  return true
end
kitty.sent = {}
require("ticker.sidebar").redraw()
local side_cells = image_cells(S.side.buf, S.side.ns)
local row_charts, chart_cells = 0, 0
for _, n in pairs(side_cells) do
  if n == S.side.H * S.side.cw then
    chart_cells = chart_cells + 1
  elseif n >= 6 and n <= 8 then
    row_charts = row_charts + 1
  end
end
eq("placeholders fill the sidebar chart", chart_cells, 1)
eq("every sidebar row has a day chart", row_charts, 12)
eq("sidebar images sent (chart, rows, price)", transmits(), 14)
kitty.sent = nil
kitty.enabled = function()
  return false
end

-- Volt deletes the board's buffers itself; since Volt 4351c5c it closes their windows first, so buffers that
-- wiped themselves with their window made it fail ("Invalid buffer id") and a rebuild never reopened the board
check(
  "the board's buffers outlive their windows until Volt deletes them",
  vim.bo[S.board.buf].bufhidden ~= "wipe" and vim.bo[S.board.dim_buf].bufhidden ~= "wipe"
)
local bufs_before = #api.nvim_list_bufs()
require("ticker.board").rebuild()
vim.wait(1000, function()
  return require("ticker.board").is_open()
end, 20)
check("a rebuild opens the board again", require("ticker.board").is_open())
eq("and leaves no buffers behind", #api.nvim_list_bufs(), bufs_before)

ticker.close()
vim.wait(100)
check("board closes", not (S.board.win and api.nvim_win_is_valid(S.board.win)))
eq("your cursor is back", vim.o.guicursor, guicursor)
check("store keeps running for the sidebar", store.running())

-- the sidebar hides the cursor while it has focus, and its selected row brightens instead
local sidebar = require "ticker.sidebar"
local code_win = api.nvim_get_current_win()
local function selected_row()
  for _, line in ipairs(sidebar.list()) do
    if line[1][1] == "▎" then
      return line[1]
    end
  end
end
local function selected_bg()
  return ("#%06x"):format(api.nvim_get_hl(0, { name = selected_row()[2] }).bg)
end
local P = require("ticker.ui.draw").palette()
eq("the selected row, sidebar in the background", selected_bg(), P.selected:lower())
api.nvim_set_current_win(S.side.win)
eq("no terminal cursor in the sidebar", vim.o.guicursor, require("ticker.ui.cursor").HIDDEN)
eq("the selected row brightens while the sidebar has focus", selected_bg(), P.selected_focus:lower())
require("ticker.board").open()
eq("still hidden in a board opened from the sidebar", vim.o.guicursor, require("ticker.ui.cursor").HIDDEN)
ticker.close()
vim.wait(100)
eq("back in the sidebar, still hidden", api.nvim_get_current_win(), S.side.win)
eq("the sidebar keeps it hidden", vim.o.guicursor, require("ticker.ui.cursor").HIDDEN)
api.nvim_feedkeys(vim.keycode "<Esc>", "x", false)
eq("Esc goes back to your code after a trip to the board", api.nvim_get_current_win(), code_win)
eq("your cursor is back after the sidebar", vim.o.guicursor, guicursor)
eq("the selected row dims back", selected_bg(), P.selected:lower())
-- a click focuses the sidebar like any window (Volt runs the action, then Neovim moves into the window), so
-- its keys work next
selected_row()[3].click()
api.nvim_set_current_win(S.side.win)
vim.wait(100)
eq("a click focuses the sidebar", api.nvim_get_current_win(), S.side.win)
eq("and hides the cursor there", vim.o.guicursor, require("ticker.ui.cursor").HIDDEN)
check("and brightens the selected row", S.side.focused)
api.nvim_feedkeys(vim.keycode "<Esc>", "x", false)
eq("Esc goes back to your code after a click", api.nvim_get_current_win(), code_win)
eq("with your cursor", vim.o.guicursor, guicursor)

-- closing the sidebar when it's the last window, with a popup open (a notification, a key screencaster):
-- popups don't count as windows to leave behind
api.nvim_set_current_win(S.side.win)
vim.cmd "only"
local popup = api.nvim_open_win(api.nvim_create_buf(false, true), false, {
  relative = "editor",
  row = 0,
  col = 0,
  width = 5,
  height = 1,
  focusable = false,
})
local closed, close_err = pcall(sidebar.close)
check("the sidebar closes when it's the last window and a popup is open", closed, close_err)
local layout = vim.tbl_filter(function(win)
  return api.nvim_win_get_config(win).relative == ""
end, api.nvim_tabpage_list_wins(0))
check(
  "and leaves an editor window in its place",
  #layout == 1 and layout[1] ~= S.side.win and not api.nvim_win_is_valid(S.side.win or -1),
  #layout
)
api.nvim_win_close(popup, true)
vim.wait(100)
check("store stops when nothing is open", not store.running())

---------------------------------------------------------------- live price: midpoint or last trade

-- One fetch through the store with a fake Alpaca provider; `open` stands in for market hours.
local function live_price(kind, sym, quote, setup_opts, open)
  ticker.setup(vim.tbl_extend("force", { provider = "sim", renderer = "blocks" }, setup_opts))
  local p = alpaca.new(kind)
  p.quotes = function(_, _, cb)
    cb(nil, { [sym] = vim.deepcopy(quote) })
  end
  p.bars = function(_, _, _, cb)
    cb(nil, {})
  end
  store.provider, store.list = p, { sym }
  local market_open = store.market_open
  store.market_open = function()
    return open
  end
  store.refresh_now()
  store.step()
  store.market_open = market_open
  return store.quotes[sym] or {}
end

local btc = { price = 61179.76, mid = 61202.25, t = os.time() }
local lq = live_price("crypto", "BTC/USD", btc, {})
eq("crypto shows the midpoint by default", lq.price, 61202.25)
eq("the last trade is kept beside it", lq.last, 61179.76)
eq(
  "crypto can show the last trade",
  live_price("crypto", "BTC/USD", btc, { price = { crypto = "trade" } }).price,
  61179.76
)
eq(
  "no usable quote falls back to the trade",
  live_price("crypto", "BTC/USD", { price = 1, t = os.time() }, {}).price,
  1
)
local aapl = { price = 231.1, mid = 231.15, t = os.time() }
eq("stocks show the last trade by default", live_price("stocks", "AAPL", aapl, {}, true).price, 231.1)
eq(
  "stocks can show the midpoint in session",
  live_price("stocks", "AAPL", aapl, { price = { stocks = "mid" } }, true).price,
  231.15
)
eq(
  "stocks show the last trade after hours",
  live_price("stocks", "AAPL", aapl, { price = { stocks = "mid" } }, false).price,
  231.1
)
ticker.setup { provider = "sim", renderer = "blocks" }

---------------------------------------------------------------- markets: stocks and crypto

do
  local keys = require "ticker.keys"
  local real_alpaca, key = keys.alpaca, nil
  keys.alpaca = function()
    return key
  end
  local notes = {}
  vim.notify = function(msg)
    notes[#notes + 1] = msg
  end

  ticker.setup { renderer = "blocks" }
  store.market, key = nil, { id = "test", secret = "test" }
  store.init(true)
  eq("a key starts on stocks", store.mode .. " " .. store.list[1], "stocks SPY")
  check("m switches to crypto", store.toggle_market() and store.mode .. " " .. store.list[1] == "crypto BTC/USD")
  check("and back to stocks", store.toggle_market() and store.mode == "stocks")

  local tab_act = function(m)
    return { hover = { id = "test_" .. m } }
  end
  local ui_mod = require "ticker.ui"
  local tabs, at, w = ui_mod.market_tabs(tab_act, "Watchlist")
  local text = ""
  for _, c in ipairs(tabs) do
    text = text .. c[1]
  end
  eq("the tabs, with icons", text, "\u{F012A} Stocks   \u{F0813} Crypto")
  check("no lock with a key", not text:find("\u{F0341}", 1, true))
  eq("the bar sits under the shown one, icon included", at .. "," .. w, "0,8")
  check(
    "the market shown is bold",
    api.nvim_get_hl(0, { name = tabs[2][2] }).bold and not api.nvim_get_hl(0, { name = tabs[5][2] }).bold
  )
  local rule = ui_mod.tab_rule(at, w, 30)
  eq(
    "the rule: the accent bar, then the rest",
    rule[1][1] .. "|" .. rule[2][1],
    ("━"):rep(8) .. "|" .. ("─"):rep(22)
  )
  require("ticker.config").options.icons = false
  tabs, at, w = ui_mod.market_tabs(tab_act, "Watchlist")
  eq("without icons: the words alone", tabs[1][1] .. tabs[2][1] .. tabs[3][1] .. " " .. w, "Stocks   Crypto 6")
  require("ticker.config").options.icons = true

  -- the spinner: a frame while the first bars are on their way, and the timer stops once nothing asks
  local spinner = require "ticker.ui.spinner"
  store.status = { state = "loading" }
  local status = require("ticker.ui.draw").status(store, false, { "ticker.test", "x" })
  check(
    "loading shows a braille frame",
    ("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"):find(vim.trim(status[1][1]), 1, true) ~= nil,
    status[1][1]
  )
  eq("and the word", status[2][1], "Loading")
  local msg, frame = store.empty_chart("SPY", 1, "ticker.test")
  check("an empty chart spins while its bars load", msg == "Loading SPY" and frame ~= nil, msg)
  store.bars.SPY = { ["1D"] = { t = {}, c = {}, fetched = os.time() } }
  msg, frame = store.empty_chart("SPY", 1, "ticker.test")
  check("an empty answer says so, without spinning", msg == "No trades in this period" and frame == nil, msg)
  store.status = { state = "stale" }
  msg, frame = store.empty_chart("QQQ", 1, "ticker.test")
  check("no spinning while Alpaca can't be reached", frame == nil and msg:find "reach" ~= nil, msg)
  check("the spinner runs while asked", spinner.running())
  spinner.tick()
  spinner.tick()
  check("and stops by itself", not spinner.running())
  local hints = require "ticker.ui.hints"
  check(
    "with a key: the market hint, not connect",
    hints.applies { live = true } and not hints.applies { keyless = true }
  )

  key, store.market = nil, nil
  store.init(true)
  eq("no key starts on crypto", store.mode, "crypto")
  local keyless_tabs = ui_mod.market_tabs(tab_act, "Watchlist")
  eq("a lock on Stocks", keyless_tabs[3] and keyless_tabs[3][1], " \u{F0341}")
  check("and only there", #keyless_tabs == 6, #keyless_tabs)
  check("without a key: the connect hint", hints.applies { keyless = true })

  -- picking Stocks without a key shows your watchlist locked, with a card on how to connect; no prompt yet
  local real_connect, connecting = ticker.connect, false
  ticker.connect = function()
    connecting = true
  end
  check("picking stocks without a key locks them", store.set_market "stocks" and store.mode == "locked")
  eq("your stock watchlist, without prices", store.list[1] .. " " .. tostring(store.quotes.SPY), "SPY nil")
  eq("and no feed", store.status.state, "locked")
  check("which fetches nothing", pcall(store.step))
  vim.wait(100)
  check("nothing asks for the key yet", not connecting)
  local tabs_l, at_l, w_l = ui_mod.market_tabs(tab_act, "Watchlist")
  check("Stocks is the tab shown", api.nvim_get_hl(0, { name = tabs_l[2][2] }).bold)
  eq("its bar ends under the lock", at_l .. "," .. w_l, "0,10")
  check("no period or symbol hints, with nothing to show", not hints.applies { data = true })
  check("but the market and connect ones", hints.applies { live = true } and hints.applies { keyless = true })

  ticker.open()
  local all = table.concat(vim.tbl_values(texts(S.board.buf, S.board.ns)), "\n")
  local card = ui_mod.connect_card
  check("the board says what's needed", all:find(card.title, 1, true) and all:find(card.note, 1, true))
  check(
    "with three buttons and their keys",
    all:find("Get a free key  o", 1, true) and all:find("Enter my key  c", 1, true) and all:find("Back to crypto  m", 1, true),
    all
  )
  check("that it isn't connected", all:find("Not connected", 1, true))
  check("and your watchlist, without prices", all:find("NVDA", 1, true) and all:find("—", 1, true))
  eq("the board keeps its size", api.nvim_win_get_height(S.board.win), full_board_height)

  local opened, real_open = nil, vim.ui.open
  vim.ui.open = function(url)
    opened = url
    return {}, nil
  end
  api.nvim_feedkeys("o", "x", false)
  eq("o opens Alpaca's site", opened, "https://app.alpaca.markets")
  vim.ui.open = function()
    return nil, "no handler found"
  end
  notes = {}
  store.open_signup()
  check("without a browser, it says where to go", notes[1] and notes[1]:find("app.alpaca.markets", 1, true), notes[1])
  vim.ui.open = real_open
  ui_mod.connect_runs.connect()
  vim.wait(200, function()
    return connecting
  end, 10)
  check("Enter my key asks for it", connecting)
  ticker.connect = real_connect

  ticker.sidebar()
  local side_all = table.concat(vim.tbl_values(texts(S.side.buf, S.side.ns)), "\n")
  check("the sidebar has the card too", side_all:find("Live stock prices", 1, true) and side_all:find("Back to crypto", 1, true))
  check("its lines fit", vim.iter(vim.tbl_values(texts(S.side.buf, S.side.ns))):all(function(l)
    return vim.api.nvim_strwidth(l) <= S.side.W
  end))
  require("ticker.sidebar").close()
  ticker.close()
  vim.wait(100)

  ui_mod.connect_runs.crypto()
  eq("Back to crypto", store.mode, "crypto")
  check("m locks stocks again", store.toggle_market() and store.mode == "locked")
  check("and goes back to crypto", store.toggle_market() and store.mode == "crypto")

  key, store.market = { id = "test", secret = "test" }, nil
  ticker.setup { renderer = "blocks", market = "crypto" }
  store.init(true)
  eq("market = crypto starts on crypto with a key", store.mode, "crypto")
  ticker.setup { renderer = "blocks", market = "forex" }
  eq("a bad market falls back to stocks", require("ticker.config").options.market, "stocks")

  ticker.setup { provider = "sim", renderer = "blocks" }
  store.init(true)
  check("simulated prices don't switch", not store.set_market "crypto" and store.mode == "sim")
  eq("simulated prices have one title", require("ticker.ui").market_tabs(tab_act, "Watchlist")[1][1], "Watchlist")
  check("nor do they show the market or connect hints", not hints.applies { live = true } and not hints.applies {
    keyless = true,
  })

  keys.alpaca, vim.notify, store.market = real_alpaca, real_notify, nil
end

---------------------------------------------------------------- names from Alpaca

do
  local keys, names, draw = require "ticker.keys", require "ticker.names", require "ticker.ui.draw"
  local real_alpaca = keys.alpaca
  keys.alpaca = function()
    return { id = "PKTEST", secret = "test" }
  end
  names.reset()
  require("ticker.cache").clear()

  -- a stocks provider that answers at once: no prices, and these listings
  local asked
  local listings = { MDB = { name = "MongoDB" }, ANT = false, NEWCO = "fail" }
  local function fake()
    local p = store.provider
    asked = {}
    p.quotes = function(_, _, cb)
      cb(nil, {})
    end
    p.bars = function(_, _, _, cb)
      cb(nil, {})
    end
    p.asset = function(_, sym, cb)
      asked[#asked + 1] = sym
      if listings[sym] == "fail" then
        return cb { kind = "net", msg = "timeout" }
      end
      cb(nil, listings[sym])
    end
  end

  ticker.setup { renderer = "blocks", stocks = { "AAPL", "MDB", "ANT", { "PLTR", name = "Palantir" }, "NEWCO" } }
  store.market = nil
  store.init(true)
  eq("a symbol alone at first", store.info.MDB.name, "MDB")
  fake()
  store.step()
  eq("only stocks known by their symbol are looked up, one at a time", table.concat(asked, ","), "MDB,ANT,NEWCO")
  eq("a listed one gets its name", store.info.MDB.name, "MongoDB")
  check("an unlisted one is marked", store.missing.ANT and store.info.ANT.name == "ANT")
  eq("and its chart says so", store.empty_chart("ANT", 1, "ticker.test", true), "Alpaca doesn't list ANT")
  eq("a failed lookup keeps the symbol", store.info.NEWCO.name, "NEWCO")
  eq("your own name stays", store.info.PLTR.name, "Palantir")
  asked = {}
  store.step()
  eq("a failed lookup waits before asking again", #asked, 0)

  names.reset() -- read back from disk, as in a new Neovim
  store.init(true)
  eq("names are kept on disk", store.info.MDB.name, "MongoDB")
  check("and so are unlisted symbols", store.missing.ANT)
  fake()
  store.step()
  eq("so only the failed one is asked again", table.concat(asked, ","), "NEWCO")

  -- how the views show a name
  local function line_text(info, w)
    local s = ""
    for _, c in ipairs(draw.name_line(info, w, "N", "S")) do
      s = s .. c[1]
    end
    return s
  end
  eq("name and symbol", line_text({ name = "MongoDB", sym = "MDB" }, 30), "MongoDB  MDB")
  eq("a symbol without a name shows once", line_text({ name = "ANT", sym = "ANT" }, 30), "ANT")
  local tsmc = "Taiwan Semiconductor"
  eq("a long name drops the symbol", line_text({ name = tsmc, sym = "TSM" }, 22), tsmc)
  eq("and is cut to fit", line_text({ name = tsmc .. " Manufacturing", sym = "TSM" }, 12), "Taiwan Semi…")
  eq("clip leaves what fits", draw.clip("NVIDIA", 6), "NVIDIA")

  keys.alpaca, store.market = real_alpaca, nil
  ticker.setup { provider = "sim", renderer = "blocks" }
  store.init(true)
end

---------------------------------------------------------------- price alerts

do
  local alerts, ui_alerts = require "ticker.alerts", require "ticker.ui.alerts"
  local keys, ui_mod = require "ticker.keys", require "ticker.ui"
  local real_alpaca, real_session, real_new, real_tell = keys.alpaca, time.session, alpaca.new, alerts.can_tell
  local notes = {}
  vim.notify = function(msg)
    notes[#notes + 1] = msg
  end
  local key = { id = "PKTEST", secret = "test" }
  keys.alpaca = function()
    return key
  end
  local in_hours, front = true, true
  time.session = function(t)
    return in_hours and t - 3600 or t + 3600, t + 7200, 2
  end
  alerts.can_tell = function()
    return front
  end

  -- typed prices
  -- stylua: ignore
  for text, want in pairs {
    ["190"] = 190, [" $1,900.50 "] = 1900.5, ["1900."] = 1900, [".5"] = 0.5, ["190.126"] = 190.13, ["0.06126"] = 0.0613,
    ["+5%"] = 105, ["-3 %"] = 97, ["−2.5%"] = 97.5, ["59,660"] = 59660,
  } do
    eq("price " .. text, alerts.parse(text, 100), want)
  end
  for _, text in ipairs { "", "abc", "190,5", "5%", "-100%", "0", "-5", "1e5", "0x10", "1.2.3", "inf" } do
    eq("not a price: " .. text, alerts.parse(text, 100), nil)
  end

  -- the background checks, with a fake Alpaca
  local asked, price, fail = {}, {}, nil
  alpaca.new = function(kind, creds)
    return {
      kind = kind,
      creds = creds,
      quotes = function(_, syms, cb)
        asked[#asked + 1] = kind .. ":" .. table.concat(syms, ",")
        local out = {}
        for _, sym in ipairs(syms) do
          out[sym] = price[sym] and vim.tbl_extend("keep", price[sym], { t = os.time() }) or nil
        end
        cb(fail, not fail and out or nil)
      end,
    }
  end
  ticker.setup { renderer = "blocks" }
  check("no alerts: nothing runs", not alerts.running() and not vim.uv.fs_stat(alerts.path()))

  local up = alerts.set("NVDA", 190, 184.2)
  check("above the price, it waits for a rise", up and up.dir == "above" and up.market == "stocks")
  check("and the checks start", alerts.running())
  eq("the same one twice", alerts.set("NVDA", 190, 184.2), nil)
  eq("the price it has now", alerts.set("NVDA", 184.2, 184.2), nil)
  local down = alerts.set("BTC/USD", 60000, 61000)
  check("below it, for a fall", down and down.dir == "below" and down.market == "crypto")

  price = { NVDA = { price = 189.99 }, ["BTC/USD"] = { price = 1, mid = 60500 } }
  alerts.step()
  eq("both markets are asked, only for the alerts' symbols", table.concat(asked, " "), "stocks:NVDA crypto:BTC/USD")
  check("nothing reached: the crypto price is the midpoint", #notes == 0 and #alerts.waiting() == 2, vim.inspect(notes))
  asked = {}
  alerts.step()
  eq("not again before it is due", #asked, 0)

  local q190 = { NVDA = { price = 190.12, at = os.time() } }
  alerts.feed("crypto", q190)
  eq("the other market's quotes don't count", #alerts.waiting(), 2)
  alerts.feed("stocks", q190)
  eq("reached: one message", table.concat(notes, "|"), "ticker: NVDA rose to 190.12 (alert at 190.00)")
  eq("and it no longer waits", #alerts.waiting(), 1)
  check("it stays marked until you look", select(2, alerts.of "NVDA") ~= nil)
  alerts.feed("stocks", q190)
  eq("it fires once", #notes, 1)

  -- another Neovim shares the file
  alerts.retry()
  check("read back from disk", #alerts.waiting() == 1 and select(2, alerts.of "NVDA") ~= nil)
  alerts.seen "NVDA"
  eq("looking at the symbol clears the mark", select(2, alerts.of "NVDA"), nil)
  local f = io.open(alerts.path(), "w")
  f:write '{"waiting":[{"sym":"AAPL","market":"stocks","price":250,"dir":"above","set":1},{"sym":"x\\u001b[2J"},7],"fired":3}'
  f:close()
  alerts.sync()
  check("what another one wrote is picked up, junk is not", #alerts.waiting() == 1 and alerts.waiting()[1].sym == "AAPL")

  -- in the background, a message waits until this Neovim is in front
  notes, front = {}, false
  alerts.feed("stocks", { AAPL = { price = 251, at = os.time() } })
  check("not announced in the background", #notes == 0 and alerts.running())
  front = true
  alerts.step()
  eq("but once in front", #notes, 1)
  check("then the checks stop", not alerts.running())
  alerts.seen "AAPL"
  check("with nothing left, the file goes", not vim.uv.fs_stat(alerts.path()))

  -- between two checks: the minute's and the day's highs and lows count when their bar began after the alert was set
  notes = {}
  local a = alerts.set("NVDA", 180, 184.2)
  local now = os.time()
  alerts.feed("stocks", { NVDA = { price = 184, at = now, min_t = a.set - 60, min_high = 185, min_low = 179 } })
  eq("a low from before the alert doesn't count", #notes, 0)
  alerts.feed("stocks", { NVDA = { price = 184, at = now, min_t = a.set, min_high = 185, min_low = 179.5 } })
  eq("one after it does", notes[1], "ticker: NVDA fell to 179.50 (alert at 180.00), now 184.00")
  alerts.seen "NVDA"
  notes, a = {}, alerts.set("NVDA", 190, 184)
  alerts.feed("stocks", { NVDA = { price = 191, at = now, day_t = a.set, high = 195, low = 183 } })
  eq("the price now comes before the day's high", notes[1], "ticker: NVDA rose to 191.00 (alert at 190.00)")
  alerts.seen "NVDA"

  -- outside market hours: one look, for what happened while Neovim was closed
  notes, in_hours = {}, false
  alerts.set("AMD", 250, 241)
  alerts.feed("stocks", { AMD = { price = 242, at = now } })
  alerts.feed("stocks", { AMD = { price = 255, at = now } })
  eq("after hours, alerts wait for the market to open", #notes, 0)
  asked = {}
  alerts.step()
  eq("and nothing is asked", #asked, 0)
  in_hours = true
  alerts.feed("stocks", { AMD = { price = 255, at = now }, MSFT = { price = 1 } })
  eq("then they fire", notes[1], "ticker: AMD rose to 255.00 (alert at 250.00)")

  -- several at once make one line; an alert for a symbol on no watchlist leaves no mark behind
  alerts.set("AMD", 260, 255)
  alerts.set("MSFT", 500, 510)
  alerts.set("ZZZ", 5, 4)
  notes = {}
  alerts.feed("stocks", { AMD = { price = 261 }, MSFT = { price = 499 }, ZZZ = { price = 6 } })
  eq("several at once", notes[1], "ticker: 3 price alerts: AMD 261.00, MSFT 499.00, ZZZ 6.00")
  eq("no mark nobody can see", select(2, alerts.of "ZZZ"), nil)
  alerts.seen "AMD"
  alerts.seen "MSFT"

  -- when the checks fail
  alerts.set("NVDA", 190, 184)
  alerts.retry()
  notes, asked, fail = {}, {}, { kind = "auth", status = 403 }
  alerts.step()
  check("a rejected key is said", notes[1] and notes[1]:find("rejected the key", 1, true), notes[1])
  alerts.step()
  check("once, and not asked again at once", #notes == 1 and #asked == 1)
  fail = { kind = "net", msg = "timeout" }
  alerts.retry()
  alerts.step()
  check("a network error stays quiet", #notes == 1 and alerts.health("stocks").err == "timeout")
  key, fail, asked = nil, nil, {}
  alerts.retry()
  alerts.step()
  eq("without a key, stocks aren't asked for", #asked, 0)
  key = { id = "PKTEST", secret = "test" }

  -- the commands
  notes = {}
  price = { TSLA = { price = 431.8 }, ["SOL/USD"] = { price = 150, mid = 151 } }
  ticker.command { "alert", "tsla", "+10%" }
  eq(":Ticker alert asks for the price first", notes[1], "ticker: alert set for when TSLA rises to 474.98")
  ticker.command { "alert", "sol", "140" }
  eq("a coin by its short name", notes[2], "ticker: alert set for when SOL falls to 140.00")
  ticker.command { "alert", "NOPE", "1" }
  eq("a symbol Alpaca doesn't have", notes[3], "ticker: Alpaca has no price for NOPE")
  ticker.command { "alert", "TSLA", "soon" }
  check("not a price", notes[4]:find('"soon" isn\'t a price', 1, true), notes[4])
  eq("completes subcommands", table.concat(ticker.complete("al", "Ticker al"), " "), "alert alerts")
  eq("completes symbols", table.concat(ticker.complete("a", "Ticker alert a"), " "), "AAPL AAVE AMD AMZN AVAX AVGO")
  eq("but not after one", #ticker.complete("", "Ticker alert NVDA "), 0)

  local real_select, real_input, shown = vim.ui.select, vim.ui.input, nil
  vim.ui.select = function(items, opts, cb)
    shown = vim.tbl_map(opts.format_item, items)
    cb(items[2])
  end
  ticker.command { "alerts" }
  eq("the list", table.concat(shown, " | "), "NVDA rises to 190.00 | SOL falls to 140.00 | TSLA rises to 474.98")
  check("choosing one removes it", #alerts.waiting() == 2 and notes[#notes]:find("removed", 1, true), notes[#notes])
  for _, w in ipairs(alerts.waiting()) do
    alerts.remove(w)
  end
  ticker.command { "alerts" }
  check("an empty list says how to set one", notes[#notes]:find("Press a", 1, true), notes[#notes])

  -- in the views
  alpaca.new, keys.alpaca = real_new, real_alpaca
  ticker.setup { provider = "sim", renderer = "blocks" }
  store.init(true)
  S.sym, S.period = nil, 1
  ticker.open()
  vim.wait(3000, function()
    return store.status.state == "live" and store.bars.SPY ~= nil
  end, 20)
  local prompt, typed
  vim.ui.input = function(opts, cb)
    prompt = opts
    cb(typed)
  end
  local function board()
    return texts(S.board.buf, S.board.ns)
  end
  local function hold(sym, p) -- the simulator moves prices; hold one still
    local s = store.provider:sym(sym)
    s.price, s.base, s.vol = p, p, 0
  end
  local v0 = store.view("SPY", 1, S.board.cw)
  local mid = (math.min(unpack(v0.vals)) + math.max(unpack(v0.vals))) / 2
  typed = fmt.plain(mid)
  if typed == fmt.plain(store.quotes.SPY.price) then
    typed = fmt.plain(mid + 0.5)
  end
  api.nvim_feedkeys("a", "x", false)
  check("a asks, with the price now", prompt and prompt.prompt:find("Alert for SPY (now ", 1, true) and not prompt.default)
  local all = board()
  local target = fmt.price(tonumber(typed))
  check("the alert shows beside the name", all[1]:find("SPY   \u{F009C} " .. target, 1, true), all[1])
  check("on its card", table.concat(all, "\n"):find("SPY \u{F009C} ", 1, true))
  local on_line
  for _, l in pairs(all) do
    on_line = on_line or l:find("┄", 1, true) and l:find(target, 1, true)
  end
  check("and as a line on the chart, with its price", on_line)
  for i, l in pairs(all) do
    check("board line " .. i .. " still fits", vim.fn.strwidth(l) <= S.board.w + 1, l)
  end
  api.nvim_feedkeys("hhh", "x", false)
  typed = ""
  api.nvim_feedkeys("a", "x", false)
  check("at the crosshair, it starts with the price there", prompt.default and tonumber(prompt.default), prompt.default)
  api.nvim_feedkeys(vim.keycode "<Esc>", "x", false)

  ticker.sidebar()
  local side_text = texts(S.side.buf, S.side.ns)
  check("a bell in the sidebar", side_text[3]:find("SPY \u{F009C} ", 1, true), side_text[3])
  for i, l in pairs(side_text) do
    check("sidebar line " .. i .. " still fits", vim.fn.strwidth(l) <= S.side.W, l)
  end

  alerts.remove(alerts.waiting()[1])
  local qqq = store.quotes.QQQ.price
  alerts.set("QQQ", tonumber(fmt.plain(qqq + 5)), qqq)
  hold("QQQ", qqq + 6)
  notes = {}
  store.refresh_now()
  vim.wait(2000, function()
    return #notes > 0
  end, 20)
  check("the view's own prices fire it", notes[1] and notes[1]:find("QQQ rose to", 1, true), notes[1])
  check("the card's bell rings", table.concat(board(), "\n"):find("QQQ \u{F009E} ", 1, true))
  ui_mod.cycle(1)
  check("its header says what happened", board()[1]:find("\u{F009E} rose to ", 1, true), board()[1])
  ui_mod.cycle(1)
  check("moving on clears it", not table.concat(board(), "\n"):find("\u{F009E}", 1, true))

  -- alerts less than a chart row apart share a line, so that every line has its price beside it
  local draw_mod = require "ticker.ui.draw"
  local function rows_of(prices, now)
    local out = {}
    for r, line in vim.spairs(draw_mod.alert_rows(prices, 100, 110, 10, now)) do -- each row is 1 high
      out[#out + 1] = ("%d:%g+%d"):format(r, line.price, line.more)
    end
    return table.concat(out, " ")
  end
  eq("two on one row share a line, the nearest one's", rows_of({ 105.2, 105.9 }, 104), "5:105.2+1")
  eq("nearest from above too", rows_of({ 105.2, 105.9 }, 107), "5:105.9+1")
  eq("also across a row's edge", rows_of({ 104.9, 105.1 }, 104), "6:104.9+1")
  eq("a row apart, each has its own", rows_of({ 104.5, 105.5 }, 104), "5:105.5+0 6:104.5+0")
  eq("beyond the chart, none", rows_of({ 99, 111 }, 104), "")
  local label = {}
  draw_mod.price_label(label, 5, { w = 32, fmt = fmt.price }, 20, { price = 105.2, more = 1 }, 100, 110, 10)
  eq("the label says there is another", table.concat(vim.tbl_map(function(c)
    return c[1]
  end, label)), "   105.20 +1")
  label = {}
  draw_mod.price_label(label, 5, { w = 32, fmt = fmt.price }, 20, { price = 46974.79, more = 1 }, 1, 2, 10)
  eq("unless it doesn't fit", table.concat(vim.tbl_map(function(c)
    return c[1]
  end, label)), "   46,974.79")

  -- the popup: shown with Neovim's own vim.notify, left to a notification plugin otherwise
  local popup = require "ticker.ui.popup"
  local function popups()
    return vim.tbl_map(function(win)
      return table.concat(api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false), "|")
    end, popup.windows())
  end
  check("a replaced vim.notify is a plugin's", not alerts.plain_notify())
  eq("so the alerts above made no popup", #popup.windows(), 0)
  local ours = vim.notify
  vim.notify = setmetatable({}, { __call = function() end })
  check("nvim-notify's is a table", not alerts.plain_notify())
  vim.notify = real_notify
  check("Neovim's own is known", alerts.plain_notify())
  alerts.set("QQQ", 1000, 900)
  local win0 = api.nvim_get_current_win()
  alerts.feed("sim", { QQQ = { price = 1001 } })
  vim.notify = ours
  local at = fmt.price(1000)
  eq("one popup", #popup.windows(), 1)
  check(
    "with what happened",
    popups()[1]:find("\u{F009E}  QQQ rose to 1,001.00 |", 1, true) and popups()[1]:find("alert at " .. at .. " · ", 1, true),
    popups()[1]
  )
  eq("which doesn't take the cursor", api.nvim_get_current_win(), win0)
  local conf = api.nvim_win_get_config(popup.windows()[1])
  check("over the board", conf.zindex > api.nvim_win_get_config(S.board.win).zindex)
  local function fired(sym, n)
    return { sym = sym, market = "sim", price = n, at = n, dir = "below", fired = os.time() }
  end
  popup.show { fired("AMD", 1), fired("TSM", 2) }
  eq("several stack", #popup.windows(), 3)
  local r1, r2 = unpack(vim.tbl_map(function(win)
    return api.nvim_win_get_position(win)[1]
  end, popup.windows()))
  check("without overlapping", r2 - r1 >= 4, r1 .. " " .. r2)
  local many = {}
  for n = 1, 9 do
    many[n] = fired("AMD", n)
  end
  popup.show(many)
  check("many are counted", #popup.windows() == 4 and popups()[4]:find("6 more price alerts", 1, true), popups()[4])
  popup.SECONDS = 0.05
  popup.clear()
  popup.show { fired("AMD", 1) }
  check("one shows", #popup.windows() == 1)
  vim.wait(500, function()
    return #popup.windows() == 0
  end, 10)
  eq("and goes by itself", #popup.windows(), 0)
  popup.SECONDS = 10
  alerts.seen "QQQ"

  -- :checkhealth
  local reports, real_health = {}, vim.health
  alerts.set("NVDA", 9999, 184)
  vim.health = setmetatable({}, {
    __index = function()
      return function(msg)
        reports[#reports + 1] = msg
      end
    end,
  })
  require("ticker.health").check()
  vim.health = real_health
  check("checkhealth lists them", table.concat(reports, "\n"):find("1 waiting on sim (NVDA)", 1, true))
  alerts.remove(alerts.waiting()[1])

  -- the hints for both keys, where they work
  local hints_mod = require "ticker.ui.hints"
  hints_mod.toggle()
  local ribbon = board()
  check("the board hints at a", ribbon[#ribbon]:find("a alert", 1, true), ribbon[#ribbon])
  hints_mod.toggle()

  vim.ui.select, vim.ui.input = real_select, real_input
  require("ticker.sidebar").close()
  ticker.close()
  vim.wait(100)
  eq("nothing left running", alerts.running(), false)
  alerts.can_tell, time.session, vim.notify, store.market = real_tell, real_session, real_notify, nil
end

---------------------------------------------------------------- report

io.stdout:write(("\n%d passed, %d failed\n"):format(passed, #failed))
for _, f in ipairs(failed) do
  io.stdout:write("  FAIL " .. f .. "\n")
end
vim.cmd(#failed == 0 and "qa!" or "cq!")
