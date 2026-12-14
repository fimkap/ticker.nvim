# Ticker v2 — from demo to daily tool

v1 (see `SPEC.md`) is a modal float with simulated prices: good to look at, useless while you code.
v2 makes Ticker something you keep open while you work, fed by real prices, configured by you, and — on terminals that can — drawn with real pixels.

Status (2026-12-01): stage 1 is built in this repository: the board and the sidebar on real data, the keyless crypto demo, `:Ticker connect`, the disk cache, `:checkhealth ticker`, and Kitty pixel charts. The tape, widgets, dragging and braille are still proposals. **Verify** marks a fact to confirm before relying on it.

Built as specified, with these differences:

- **Dimming** behind the board is a black float blended over the editor, tinted with a trace of the theme's background. Neovim caches blended colours across theme changes; a dim colour that never changes would keep blending in the old theme's background (seen as dark blocks behind the board after switching themes), and the tint makes each theme's dim a new colour.
- **The terminal cursor** is hidden while the board or the sidebar has focus ('guicursor' set to a fully transparent highlight, restored on leaving; `ui/cursor.lua`), so it doesn't sit in a corner as a stray mark. The command line keeps a cursor, for typing a key or an alert's price. Only the view that hid it last restores it, so going between the board and the sidebar never shows it.
- **Sidebar focus:** with the cursor gone, the sidebar's selected row brightens while the sidebar has focus (30% accent instead of 16%). `Esc` goes back to the code window you came from, even after a trip to the board, when Neovim's previous window has become the sidebar itself. A click focuses the sidebar like any window, and the `Esc` hint is a button that goes back. Clicks used to hand focus straight back, so `q` after a click went to your code and started a macro.
- **Loading** shows a braille spinner in the header and in an empty chart. It runs only while something is loading: each frame redraws just the sections that drew a spinner, and the timer stops when none did. A period that arrived empty says so instead of spinning, and so does a chart whose data can't be reached.
- **Market tabs** carry a Nerd Font icon each (a line chart, a bitcoin) and sit over a rule with an accent bar under the one shown, like the period slider's marker. Without a key, Stocks carries a lock.
- **Stocks without a key** (store mode `locked`): picking the locked tab no longer drops you into a key prompt, which left people without a key stuck at a hidden-input prompt. The views show your stock watchlist without prices and, in place of the chart, a card: what's needed (a free Alpaca key, which stays on this machine) and three buttons, Get a free key (`o`, opens app.alpaca.markets, whose address is also on the card for when no browser can open, as in Docker or over SSH), Enter my key (`c`) and Back to crypto (`m`). Nothing is fetched while locked. The board keeps its size: the card takes the height of the quote, chart, slider and stats. Hints that need data (period, inspect, symbol, refresh) hide. Enter my key, `c` and `:Ticker connect` go straight to the key prompt, which says that Esc cancels; nothing is printed above it, since that would stop first at "Press ENTER".
- **Stocks and crypto** are two markets you switch between (`m`, tabs above the watchlist, `:Ticker stocks` / `:Ticker crypto`), not a demo that a key replaces. Crypto stays keyless even with a key; `market` picks the one the views open on, and a switch lasts until Neovim exits.
- **Market hours** use the 9:30–16:00 New York rule plus what the data says (no daily bar today means a holiday; half an hour without trades means an early close). The clock endpoint isn't called.
- **Crosshair in pixel mode** is a strip a few columns wide, cut from the chart's pixels and drawn again with a dotted line through the full height and a dot ringed in the background colour. The strip is its own image over those columns, so moving the crosshair sends about 3 KB, not the whole chart.
- **Small day charts** on the cards and sidebar rows are images too, coloured by their side of the reference line (green above, red below) and filled towards it. Each is re-sent only when its symbol's data changes. Cards have three lines (symbol, price, change) and lose their top and bottom margins before the board's chart drops below 12 rows.
- **Images** alternate between two ids each, so a new picture is on screen before the old one is deleted.
- **The price** is an image two rows tall, drawn from JetBrains Mono Light outlines bundled with the plugin (16 characters, OFL) by an exact-coverage outline filler. The unit (USD) is drawn into the same image so it shares the digits' baseline. It flashes green or red for a moment on each tick, in every terminal.
- **Cell size** is read from the UI process's terminal: Neovim runs plugins in a process without one. With a guessed size Kitty would letterbox images, so the crosshair falls back to redrawing the whole chart. Ghostty's reported size includes the space left over at the window's right and bottom, so a plain division comes out a fraction too tall; the terminal then shrank and centred the chart and the crosshair strip by different margins, and the strip drifted off the chart towards its edges. The cell size is now whole pixels, rounded so any error leaves images slightly too wide, which the terminal fits by width for every image alike.
- **Company names:** Alpaca's price endpoints carry no names, so names come from a built-in table for the default symbols. A stock known only by its symbol (no table entry, no `name` in its watchlist entry) is looked up on Alpaca's trading API (`/v2/assets/{symbol}`, on the paper host for `PK…` keys and the live host for `AK…` keys, trying the other on a rejected key), one at a time once a stocks view is open. The legal name is shortened by dropping the kind of security and the legal form ("MongoDB, Inc. Class A Common Stock" → "MongoDB"). Answers are kept in the cache folder for 30 days; a symbol Alpaca doesn't list (404) for a day, and its chart says "Alpaca doesn't list ANT" instead of "No trades in this period". A failed lookup tries again after 10 minutes, a rejected key after a day; prices never wait on names. A name too long for the header drops the symbol, then is cut with "…"; a symbol without a name shows once.
- **Price alerts** (from §7) are checked for as long as Neovim runs, not only while a view is open: you are in your code when a price moves. `alerts.lua` has its own one-second timer, which exists only while alerts wait; it asks Alpaca for just their symbols, in one request per market, and an open view's quotes count as checks, so nothing is fetched twice. Alerts live in `stdpath("state")/ticker/alerts.json`, shared by every open Neovim: a change is made under a lock file, so a fired alert is claimed, and announced, by one of them, and a Neovim that knows it is in the background (`FocusLost`) leaves the message for the one in front or for when you return. A fired alert shows as a popup (`ui/popup.lua`), since Neovim's own `vim.notify` only prints a line that the next message replaces; a replaced `vim.notify` is a notification plugin's and gets the alert alone. The popup is a float you can't enter but can click (`mouse`, and `vim.on_key` swallowing the click, both since 0.11; on 0.10 it is focusable, and a right click stays Neovim's menu). It stands beside the sidebar rather than over it. A fired alert also stays in the file, with a bright bell on its symbol, until you have looked at it. On the chart, alerts less than a row apart share one line, the nearest one's, with "+1" after its price: a row has room for one label, and a line without a price looks like a bug. Stocks follow the 9:30–16:00 rule alone here: the rule that half an hour without trades means an early close would misfire on a single thinly traded symbol, and on a holiday no new trade can fire anything. Between checks, the last minute's and the day's highs and lows count when their bar began after the alert was set. The direction comes from the price at the time, which is why a price from the disk cache is never used for it. `±3 % today` and macOS notifications are left for later.
- **Crypto price and cadence:** crypto shows the bid/ask midpoint, refreshed every 5 s. Measured on 2026-12-01 over two minutes, only 2 of the 12 demo coins traded on Alpaca's crypto venue (LTC's last trade was 2.7 hours old), while every coin's quote kept moving. Stocks still show the last trade. Both are options: `price = { stocks = "trade", crypto = "mid" }` and `refresh.crypto`.
- **Not yet verified in a real Kitty or Ghostty window:** the escape sequences match the protocol and the placeholders reach the terminal intact (tested through Neovim's own terminal), but the drawn image itself has only been checked as a PNG.

---

## 1. Where Ticker lives on screen

The editor stays usable when Ticker never covers the code you are editing, never takes the keyboard unless you ask, and costs nothing when it is hidden. Four placements, sharing one data store:

| Mode | What it is | Covers code? | Takes focus? | Best for |
|---|---|---|---|---|
| **Board** (v1) | Centred float, dimmed backdrop | Yes, while open | Yes | A deliberate look: charts, periods, details |
| **Sidebar** | A real split on the right, like nvim-tree | No, it takes columns | Not on opening; a click or `<C-w>l` focuses it, like any window | All-day monitoring next to code |
| **Tape** | One line in the tabline (yours is free: `tabufline.enabled = false`) | No | No | Ambient: glance without moving your eyes |
| **Widgets** | Tiny pinned floats, one symbol each, dragged out of the board | Partly, a corner | No | One or two symbols you care about today |

### Sidebar

```
 Watchlist            ● 14:32
 ────────────────────────────
 SPY    681.24       ▲ 0.42%
 QQQ    598.10       ▼ 0.31%
▎NVDA   184.20       ▲ 3.24%      ← selected: accent bar + tint
 AAPL   231.10       ▲ 0.80%
 …
 ────────────────────────────
 NVIDIA                  NVDA
 184.20      ▲ 5.78    3.24%
 ▁▂▃▅▄▆▇█▇▆▇█  (chart, 8 rows)
 1D  5D  1M  6M  1Y  5Y
```

- **Window:** `vertical botright split`, 34 columns by default, with `winfixwidth`, `winfixbuf`, no number column and no statusline content (`:setlocal statusline=\ `).
- **Layout:** one row per symbol instead of the 4×N card grid. The selected symbol's mini chart sits underneath.
- **Resizing:** Volt fixes section heights when the buffer is built, so on `WinResized` Ticker rebuilds the buffer (`gen_data` + `run` again). That is cheap at this size.
- **Toggle:** `:Ticker sidebar`, or `<leader>ts`.

### Tape

```
 SPY 681.24 ▲0.42%   QQQ 598.10 ▼0.31%   NVDA 184.20 ▲3.24%   AAPL 231.10 ▲0.80%   ●14:32
```

- **Rendering:** a `%!v:lua.require'ticker.tape'.render()` tabline with `showtabline=2`. No window, no buffer, no Volt.
- **Overflow:** when the line is too long, symbols rotate one place every refresh, so nothing scrolls continuously and the line doesn't twitch.
- **Clicks:** each symbol is a `%@...@` click region that opens the board on that symbol.
- **Alternative:** a NvChad statusline module (`M.ui.statusline.modules`), for people who keep the tabline.

### Widgets (drag a company out)

```
 NVDA      ▲ 3.24%
 184.20   ▁▂▃▅▆▇█
```

- **Window:** a 2-line, about 20-column float with `focusable = false`, `mouse = true` and `zindex = 45`. Its border is the background colour, as in v1.
- **Creating one:**
  - Press on a card in the board or sidebar and drag. A ghost card follows the mouse (`getmousepos().screenrow/screencol` on `<LeftDrag>`).
  - Release outside the board and the widget is created there. Release inside the grid and the watchlist is reordered.
  - From the keyboard, `p` pins the card under the cursor to the next free corner.
- **Using it:**
  - Click opens the board on that symbol.
  - Drag moves it.
  - A `×` appears on hover and closes it.
- **Position:** stored relative to the nearest editor corner (anchor `NE`, `SE`, …), so it stays put when the terminal resizes.
- **Staying out of the way:** when the cursor's screen position enters a widget's rectangle, the widget hides (`hide = true`) until the cursor leaves. It never covers what you are typing.
- **Persistence:** widgets are saved in the state file (§4) and come back next session.
- **Verify:** mouse behaviour in a short spike.
  - Does `<LeftDrag>` keep arriving in the board buffer while the pointer is over another window?
  - Does a `focusable = false, mouse = true` float receive `<LeftDrag>` without stealing focus?
  - Fallback if not: the keyboard `p` path, and moving a widget with `<C-Arrow>` while it has focus.

### Board changes

- **Toggling:** `<leader>tk` toggles. `q`, or the mapping again, hides the board but keeps the data store and timers if the sidebar, tape or widgets are still showing.
- **Tab mode:** `:Ticker tab` opens the board as a full tab page instead of a float. You switch to it with `gt` and back, and nothing floats over your code.

---

## 2. Real data

### Bring your own key

Ticker never ships an API key. As with AI plugins, each user signs up with a provider and gives Ticker their own key (§6 says where it's kept). What works without a key is a demo, and Ticker says so on screen.

| Mode | Needs | Shows | Footer |
|---|---|---|---|
| **Demo** (no key, the default) | Nothing | Live crypto prices from Alpaca's public crypto data: BTC, ETH, SOL and other pairs, around the clock | `Live crypto · Alpaca · :Ticker connect for stocks` |
| **Stocks** | Your free Alpaca key (or Finnhub key) | Your stock watchlist, live | `Alpaca · IEX` |
| **Simulated** | Nothing; chosen explicitly with `provider = "sim"` | Today's simulated board, for offline work and screenshots | `simulated data` |

- **Why a crypto demo:** it is the only real, official, keyless data I found. Alpaca's documented crypto endpoints answered without a key (tested 2026-12-01), while its stock endpoints return 401 without one. The demo uses the same adapter as stocks, so connecting a key changes the data, not the code path.
- **Never silently fake:** if the network fails, Ticker shows the last cached prices marked stale. It never falls back to simulated prices that could pass for real ones.
- **Connecting:** `:Ticker connect alpaca` opens Alpaca's sign-up page with `vim.ui.open`, asks for the key ID and secret with `inputsecret()`, stores them as §6 describes and switches the board to stocks. `:checkhealth ticker` reports which mode is active and why.
- **Verify in the spike:**
  - the keyless crypto rate limit, which Alpaca doesn't state for unauthenticated calls;
  - how flat the charts look in quiet hours: prices come from Alpaca's own crypto venue, where many minutes have no trades (bars with `n: 0`).

### Providers

Ticker talks to providers through one small interface. The provider is configurable; the store and the views never know which one is in use.

```lua
---@class ticker.Provider
---@field name string
---@field limits { per_min: integer, batch: boolean, stream_symbols: integer? }
---@field quotes fun(syms: string[], cb: fun(err?, quotes: table<string, ticker.Quote>))
---@field bars fun(sym: string, period: string, cb: fun(err?, bars: ticker.Bar[]))
---@field clock fun(cb: fun(err?, clock: { open: boolean, next_open: integer, next_close: integer }))
```

What the free tiers offer, from the providers' own pages, read on 2026-11-30:

| Provider | Free limits | Real-time on free? | Streaming on free | Notes |
|---|---|---|---|---|
| **Alpaca** (Basic) | 200 calls/min | Yes, **IEX exchange only** | WebSocket, 30 symbols, 1 connection | Stocks need a free account and API keys; crypto data needs no key. Historical bars back to 2016. Batched multi-symbol endpoints. $99/mo for all exchanges. |
| **Finnhub** (Free) | 60 calls/min | Not confirmed (the site wouldn't load for me) | WebSocket, 50 symbols (per its pricing page, via search) | Single-symbol quote endpoint, so 12 symbols means 12 calls. |
| **Twelve Data** (Basic) | 8/min, 800/day | Listed as real-time | About 8 trial symbols | Personal use only. 800/day is too tight for 12 symbols every 15 s. |
| **Tiingo** (Starter) | 50/hour, 1000/day | Unclear from the page | Not stated | Personal use only; "may not display or share". |
| **Alpha Vantage** (Free) | 25/day | No, premium only | — | Not viable. |
| **Massive** (ex-Polygon) | No free tier visible | — | $199/mo plan | Not for this. |
| **Yahoo** chart endpoint | No key | — | — | **Dropped.** Undocumented and unofficial. Tested 2026-12-01: plain `curl` got HTTP 429 on the very first request, with or without a browser User-Agent. Reports say it now only answers clients that imitate Chrome's TLS handshake and manage Yahoo's cookies, which means defeating its bot detection. Ticker won't do that. |

**Decided: bring your own key, with Alpaca first and Finnhub second.** No key gives the crypto demo above.

- **Why Alpaca:**
  - It is the only free tier with real-time quotes and batch endpoints.
  - One call returns the latest trade and the daily bars for every symbol on the watchlist.
  - Its WebSocket is there for later.
  - The IEX-only feed means the last trade can lag the consolidated price by a few cents on thin names; for a glance widget that's fine.
  - Keyless crypto gives the demo, and the same adapter serves stocks once a key is added.
- **Finnhub:** the second adapter, for people who'd rather not open an Alpaca account.
- **Verify:** the exact endpoints and fields in a spike:
  - batched snapshots, for the latest trade and daily bars;
  - multi-symbol bars, for the charts;
  - the market clock and calendar, for open, close and holidays.

### What real data changes in the UI

- **Indices:** the free tiers above don't list index values (SPX, NDX). Use the ETFs as stand-ins, labelled honestly: `SPY · S&P 500 ETF`, `QQQ · Nasdaq-100 ETF`.
- **Anthropic** is private, so no provider has a price. Its card is removed; Broadcom (`AVGO`) takes the twelfth place.
- **Stats:** no free provider gives market cap, so the row becomes Open, High, Low, Previous close and Volume. IEX volume is a small slice of the market's, so it is labelled `VOLUME · IEX`. Crypto shows four columns, without volume.
- **Market hours:** the clock endpoint moved. Alpaca documents `GET /v3/clock` (with `phase` and `next_market_open`) and no longer lists `/v2/clock`. Ticker uses 9:30–16:00 New York time on weekdays, treating a session day with no daily bar as a holiday and half an hour without trades as an early close.
- **Market status:** the header shows `● Live` (green) during the session, `◐ Pre` / `◐ After` outside it, and `○ Closed · opens Mon 9:30 ET` otherwise. A stale feed shows `● Stale · as of 14:32` in amber.
- **Attribution:** the footer names the source and the mode, for example `Alpaca · IEX`, replacing `simulated data`.
- **Crypto in the demo:** there is no session, so the header shows `● Live · 24/7` and the 1D chart covers the last 24 hours.

### How often to fetch

Fetch only for views that are visible, batch everything, and follow the market clock instead of guessing time zones.

| Data | Board or sidebar visible | Only tape or widgets | Market closed | Nothing visible |
|---|---|---|---|---|
| Watchlist quotes (one batched call) | every 15 s | every 60 s | once, then every 30 min | none |
| Selected symbol, 1D bars (5-min) | every 5 min; the latest quote extends the last bar in between | — | once | none |
| 5D (30-min), 1M (1-hour), 6M/1Y (daily), 5Y (weekly) | on demand, cached until the next close | — | from cache | none |
| Market clock | at start, then exactly at the next open or close | same | same | none |

- **Budget:** Alpaca at 15 s is 4 calls a minute, against a limit of 200. For Finnhub's one-symbol-per-call quotes, the scheduler stretches the interval automatically: `interval ≥ 2 × calls_per_refresh / per_min × 60 s`, which is 24 s for 12 symbols.
- **Unfocused editor:** `FocusLost` halves the rate and `FocusGained` restores it, with an immediate refresh.
- **Errors:**
  - HTTP 429 backs off exponentially (15 s, 30 s, 60 s, capped at 5 min) and turns the dot amber.
  - Network errors show the stale state and keep the last data.
- **Streaming:** later, and only if polling feels slow. Neovim has no WebSocket client, so it would need a helper process (for example `websocat`). Polling at 15 s is enough for a glance tool and keeps the dependency list at "curl".

### Caching

- **Location:** `stdpath("cache")/ticker/<provider>/<sym>-<period>.json`.
- **Expiry:** daily and weekly bars stay valid until the next session close; intraday bars until the next refresh.
- **Startup:** read the cache first, so the board paints instantly and then updates.
- **Size:** an LRU cap, by default 200 series.

---

## 3. Charts: renderers

### Blocks (v1, the default everywhere)

Eighth-blocks (`▁▂▃▄▅▆▇█`) give an area chart with 1/8-row vertical precision. Fill is a natural fit. It works in every terminal, including your Alacritty.

### Braille (new: a line mode)

- **Resolution:** each braille character (U+2800–U+28FF) is a 2×4 grid of dots, so one cell holds 8 "pixels". A braille line chart gets **2× the horizontal** and **4× the vertical** resolution of one-sample-per-column blocks. Lines are drawn with Bresenham's algorithm between consecutive points.
- **Look:** a thin, precise line, like btop's graphs, instead of a filled mass. Fill comes from tinting the background of the cells under the line, the same gradient as v1.
- **Good for:** comparing two symbols on one chart (each line in its own colour), and narrow places like the sidebar, where 2× horizontal resolution matters.
- **Limits:**
  - One foreground colour per cell, so where two lines cross in a cell, one wins.
  - The dots look grainy in some fonts; JetBrains Mono's are fine.
- Works in every terminal.

### Kitty graphics (new: real pixels)

DiffBandit's ribbons use this approach. From reading its source (`lua/diffbandit/kitty/*.lua`):

1. **Rasterise in Lua.** Draw into an RGBA byte buffer, a LuaJIT `ffi` `uint8_t[]` (plain tables as a fallback).
   - Curves are anti-aliased by sub-sampling each pixel column four times; vertical coverage is computed exactly.
   - Cell size in pixels comes from `TIOCGWINSZ` via `ffi`, because Neovim doesn't forward the `CSI 16 t` reply. It can be overridden in config.
2. **Send** with `nvim_ui_send` (new in Neovim 0.12; you have 0.12.5).
   - The command is `ESC _G a=T,U=1,f=32,o=z,i=<id>,s=<w>,v=<h>,c=<cols>,r=<rows>,q=2;<base64> ESC \`.
   - The payload is split into 4096-byte base64 chunks (`m=1` on all but the last) and zlib-compressed (`o=z`).
   - When the probe shows the terminal can read files, it writes a temp file and sends `t=t` instead. That is much cheaper for big images.
3. **Place it with Unicode placeholders** (`U=1`). Each image cell is the character U+10EEEE plus two combining diacritics for row and column, and the highlight's foreground colour encodes the image id.
   - Placeholders are ordinary text, so they scroll, clip and redraw with Neovim, and **Volt can draw them like any other chunk**. The chart section returns rows of placeholder chunks instead of block characters.
4. **Probe before use.**
   - Send a 1×1 `a=q` query plus `ESC[c` (DA1) as a sentinel, and listen on `TermResponse`. A graphics `OK` before the DA1 reply means supported.
   - DiffBandit's lesson (its issue #30): keep listening after the timeout, because a busy startup can delay the reply past 300 ms.
5. **Lifecycle.**
   - Allocate image ids in a block of our own, so they don't collide with other plugins.
   - Delete images on close with `a=d,d=I,i=<id>`.
   - Re-rasterise only when data, size, cell size or theme change.

What it buys Ticker:
- A smooth, anti-aliased line over a true pixel gradient.
- Monotone cubic smoothing, Fritsch–Carlson, which never overshoots, so the curve doesn't invent highs and lows.
- Crisp sparklines on the cards.
- Optional candles and volume.

Costs and choices:
- **Size:** a 84×14-cell chart at Retina cell size is about 1500×530 px, roughly 3 MB of raw RGBA.
  - Rows of the gradient are uniform, so zlib level 1 shrinks it to tens of KB.
  - Cap the pixel count (DiffBandit uses 4 Mpx) and use temp-file transfer locally.
- **Crosshair:** re-rasterising on every mouse move is wasteful. Instead, replace the hovered column's placeholders with a `│` text cell, which gives a free, cheap vertical line. Throttled re-rasterising (≤ 15 fps) is an option.
- **`ambiwidth`:** U+10EEEE is a private-use character, which Neovim treats as ambiguous width. Kitty mode requires `ambiwidth=single` (the default) and says so in `:checkhealth`.
- **Fallback:** the renderer is `"auto" | "kitty" | "braille" | "blocks"`. Auto picks kitty when the probe succeeds, otherwise blocks.

> **Your terminal is Alacritty 0.17, which does not implement the Kitty graphics protocol** (it supports Kitty's *keyboard* protocol, which is a different thing). DiffBandit lists Kitty and Ghostty as working, and Ghostty implements the Unicode placeholders this needs. iTerm2, Terminal.app and Zellij don't. tmux works only with passthrough enabled, and you don't use tmux. **Decide:** try Ghostty or Kitty for this, or keep Alacritty and use braille and blocks only.

---

## 4. Configuration

### Where

- **Config** (defaults you write by hand, committed with your Neovim config): `lua/configs/ticker.lua`, which matches NvChad's `lua/configs/*` pattern. It is passed to `require("ticker").setup(opts)` on first use, so startup cost stays zero. If Ticker becomes its own plugin, the same table becomes `opts = {…}` in a lazy.nvim spec.
- **State** (things you change while using it): `stdpath("state")/ticker/state.json`. It holds the watchlist order after edits, the pinned widgets and their corners, the last selected symbol and period, and whether the sidebar and tape are on.
  - Config seeds the watchlist. Once you edit it in the UI, state wins. `:Ticker reset` goes back to the config.
- **Secrets:** never in either file (§6).

```lua
-- lua/configs/ticker.lua
return {
  provider = "auto", -- "auto": Alpaca stocks with your key, else the crypto demo | "alpaca" | "finnhub" | "sim"
  stocks = {
    { "SPY", name = "S&P 500" },
    { "QQQ", name = "Nasdaq 100" },
    "NVDA", "AAPL", "MSFT", "GOOGL", "AMZN", "META", "TSLA", "TSM", "AMD", "AVGO",
  },
  crypto = { "BTC/USD", "ETH/USD", "SOL/USD", "XRP/USD", "DOGE/USD", "LTC/USD" }, -- the keyless demo
  refresh = { visible = 15, ambient = 60, closed = 1800 }, -- seconds
  views = { tape = true, sidebar = { side = "right", width = 34 } },
  chart = { renderer = "auto", default_period = "1D", smooth = true },
  colors = { up = nil, down = nil, palette = "default" }, -- or "colorblind"
  timezone = "exchange", -- or "local"
  keys = { toggle = "<leader>tk", sidebar = "<leader>ts" },
}
```

### Editing the watchlist without opening the file

- `:Ticker add NVDA` and `:Ticker remove NVDA`, or `a` and `dd` in the board or sidebar.
- `/` searches symbols with `vim.ui.select`, from the provider's asset list cached daily, so it works with Telescope too.
- `J` and `K` move the selected symbol, or drag the cards.
- Groups as tabs (`Indices · Tech · Watch`) are a later addition.

---

## 5. Efficiency

- **Zero cost when unused:** no `require` at startup (the keymap and command load Ticker lazily, as today), no timers and no network until a view opens.
- **One data store, many views:** a single scheduler fetches each refresh once, and every view subscribes. Views that aren't visible are skipped.
- **Redraw only what changed:**
  - v1 redraws every section on every tick. v2 redraws the cards whose price moved, plus the quote and the chart's last column.
  - The tape re-renders only its string.
- **Hover:** Volt redraws a hovered section twice per mouse move (clear, then set). Ticker coalesces chart hovers to one redraw per frame with `vim.schedule`, ignoring repeated moves within the same column.
- **Kitty:** rasterise on data or size change only, cache the encoded image, and use temp-file transfer.
- **HTTP:** `vim.system({ "curl", … })`, async, with `--max-time 10` and `--max-filesize 2M`. JSON is decoded with `pcall(vim.json.decode, …)` off the hot path. (`vim.net.request` exists in 0.12 but takes no headers, and Alpaca needs headers.)
- **Theme:** re-read the palette on `ColorScheme` (v1 reads it once at open), so base46 theme switches don't leave stale colours.

---

## 6. Security and privacy

- **API keys never enter the config repo.** Your Neovim config is a git repo with a GitHub remote. Keys are looked up in this order:
  1. Environment variables (`TICKER_ALPACA_KEY_ID`, `TICKER_ALPACA_SECRET`).
  2. The macOS Keychain: `security find-generic-password -s ticker-alpaca -w`, run through `vim.system`.
  3. A file outside the repo, `stdpath("data")/ticker/credentials.json`, which Ticker refuses to read unless its mode is `0600`. Not on Windows, which has no such mode: libuv reports every file there as readable by all, so the check would refuse every saved key. There the file is private through the profile folder it sits in.
- **Keys never appear in argv.** The command line of a process is visible to other users through `ps`. Headers go to curl through its stdin config (`curl -K -`), not `-H` arguments. No tokens in URLs either, so nothing lands in logs; Finnhub accepts its token as a header too.
- **Keys never appear in output:** errors and `:checkhealth` say "key present" or "key missing", never the value.
- **Untrusted text is sanitised.** Symbol names, company names and news headlines come from the network.
  - Strip control characters (including `ESC`) before rendering, and cap their length.
  - This matters doubly in Kitty mode: no network string is ever put inside an escape sequence sent by `nvim_ui_send`.
- **HTTPS only**, with certificate checks left on (no `-k`). Fixed base URLs per provider; user config can't redirect requests to arbitrary hosts without a deliberate `base_url` override.
- **Temp files** for Kitty transfer go in a `0700` directory under `stdpath("run")`, get unique names, and are deleted after the terminal reads them and on exit.
- **Terms:** free tiers are personal-use licences. Each user fetches with their own key under their own account; Ticker shows the attribution and never re-shares data. It uses documented APIs only: no scraping and no workarounds for a site's bot protection.
- **Portfolio privacy** (if §7's portfolio lands): holdings stay local in the state file, and a `privacy` toggle blurs amounts (`••••`) for screen sharing.

---

## 7. More features worth considering

| Feature | What it does | Effort |
|---|---|---|
| `:checkhealth ticker` | Provider reachable, keys present, market clock, terminal graphics probe, cell size, `ambiwidth` | Small |
| Alerts (built: see the notes at the top) | `NVDA > 190`, `±3 % today`: a `vim.notify`, a flash in the tape, an optional macOS notification | Small |
| Market clock | Pre-market, after hours and holidays from the provider's calendar, with a countdown to the open | Small |
| Crypto next to stocks | The demo already uses Alpaca's keyless crypto data; this lets a connected user keep a few coins on the stock watchlist | Small |
| Compare | Overlay a second symbol as % change from the period start (braille or Kitty) | Medium |
| Candles and volume | Half-block candles (`▀▄█`) and a 2-row volume histogram under the chart | Medium |
| Portfolio | Shares and cost basis, giving day and total P&L, with privacy mode | Medium |
| News | Headlines for the selected symbol from the provider; `gx` opens the article | Medium |
| Yank a quote | `y` copies `NVDA 184.20 ▲3.24% (14:32 ET)` | Tiny |
| Colourblind palette | Blue and orange instead of green and red; the arrows already carry direction | Tiny |
| Own repo | Extract as `ticker.nvim` (it depends only on Volt), with tests under `busted` and screenshots made by the HTML renderer we already have | Medium |

---

## 8. Plan

| Phase | Delivers | Done when |
|---|---|---|
| **1. Foundations, board and sidebar** | Own repository with `setup()`; data store and scheduler; provider interface; `sim` and `alpaca` adapters (keyless crypto demo, stocks with your key); `:Ticker connect`; keys from env, Keychain or a `0600` file; disk cache; market hours; the board on real data; the sidebar; `ColorScheme` refresh; `:checkhealth ticker` | With no key, live crypto; with a key, live stocks. Both views share one feed, show live and stale states, and paint instantly from cache |
| **2. Placement** | Tape, toggle-and-keep-alive, state file, watchlist editing, widgets with keyboard pinning | You can code all day with the sidebar or tape on |
| **3. Drag** | Mouse spike, then drag-to-widget, drag-to-reorder, hide-under-cursor | A widget can be dragged out, moved and closed with the mouse |
| **4. Renderers** | Kitty probe, rasteriser and placeholders, with fallback (built in stage 1); braille mode (to do) | Smooth pixel charts in Ghostty or Kitty; blocks unchanged in Alacritty |
| **5. Extras** | Alerts, compare, candles, portfolio, news | Pick from §7 |

## 9. Decisions (made 2026-12-01)

1. **Provider:** bring your own key, Alpaca first and Finnhub second. With no key the board shows live crypto. Local testing uses the author's own Alpaca account.
2. **Terminals:** support both kinds. Alacritty and other text-only terminals get blocks and braille; Kitty and Ghostty get pixel charts, chosen automatically by the probe. Kitty gets installed when the renderer work starts.
3. **Anthropic card:** removed. No provider can price a private company.
4. **Stage 1 modes:** the centred board, as in v1, and the sidebar. The tape and widgets come later.
5. **Repo:** Ticker moves to its own plugin repository, `ticker.nvim`, depending only on Volt. The Neovim config loads it from the local checkout.
