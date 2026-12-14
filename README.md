# ticker.nvim

[![tests](https://github.com/fimkap/ticker.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/fimkap/ticker.nvim/actions/workflows/test.yml)

A market board and sidebar for Neovim, built with [Volt](https://github.com/nvzone/volt).

<p align="center">
  <img src="docs/screenshots/board-dark.png" width="720" alt="The board in Kitty: NVIDIA's day as a pixel chart with the crosshair at 14:18, the day's stats, and the stock watchlist as cards with small day charts">
</p>

- **Board:** a centred float with one symbol's chart, a period slider (1D to 5Y), key stats and a grid of cards.
- **Sidebar:** a split beside your code with the watchlist as rows and the selected symbol's chart below. Opening it keeps you in your code; click it (or `<C-w>l`) to use its keys, and `Esc` goes back.
- **Live stocks and crypto:** stocks come from [Alpaca](https://alpaca.markets) with your own free API key; crypto needs no key. Switch between them with `m` or the tabs above the watchlist, where an accent bar marks the one shown.
- **Charts in any terminal:** charts, sparklines and large digits made of text blocks work everywhere.
- **Pixel charts** on top, in terminals that speak the Kitty graphics protocol (Kitty, Ghostty): an anti-aliased curve over a gradient, drawn in Lua, with a dotted crosshair and a dot that follows the line. Each card and sidebar row gets a small chart of the day, green above the previous close and red below, and the price is set in JetBrains Mono Light, two rows tall.
- **Quiet by default:** key hints appear only when you ask for them, with Nerd Font icons.
- **Price alerts:** press `a` on a symbol and type a price. A popup tells you when it is reached, wherever you are in Neovim.
- **Theme-aware:** colours come from your base46 theme (NvChad) or your highlight groups, and follow theme changes.

## Screenshots

The sidebar beside your code, with a small chart of the day on every row:

![The sidebar on the right of the editor: the stock watchlist with prices, changes and small day charts, and NVIDIA's day below](docs/screenshots/sidebar.webp)

The board in a light theme, with the crosshair on the S&P 500 fund at 13:06:

<p align="center">
  <img src="docs/screenshots/board-light.png" width="720" alt="The board in a light theme: SPY's day with the crosshair at 13:06, the day's stats, and the stock watchlist as cards">
</p>

## Requirements

- Neovim 0.10 or newer
- [nvzone/volt](https://github.com/nvzone/volt)
- `curl`
- Optional, for pixel charts: Kitty or Ghostty, Neovim 0.12, `termguicolors` on, and `ambiwidth=single`. Without them, the charts are text blocks.
- For the icons: a [Nerd Font](https://www.nerdfonts.com) (or set `icons = false`)

The pixel charts and the large price need no particular font: Ticker draws them itself.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "fimkap/ticker.nvim",
  dependencies = { "nvzone/volt" },
  event = "VeryLazy", -- checks your price alerts from startup; leave it out if you don't use them
  cmd = "Ticker",
  keys = {
    { "<leader>tk", function() require("ticker").toggle() end, desc = "Ticker board" },
    { "<leader>ts", function() require("ticker").sidebar() end, desc = "Ticker sidebar" },
  },
  opts = {},
}
```

Nothing runs until you open a view or set a price alert: no timers and no network.

## Use

| Command | What it does |
|---|---|
| `:Ticker` | Toggle the board |
| `:Ticker sidebar` | Toggle the sidebar |
| `:Ticker stocks` | Show your stock watchlist (without a key, how to get and enter one) |
| `:Ticker crypto` | Show crypto (no key needed) |
| `:Ticker connect` | Enter your Alpaca key for live stocks |
| `:Ticker disconnect` | Remove the saved key and go back to crypto |
| `:Ticker alert NVDA 190` | Tell you when NVDA reaches 190. Without a price it asks for one; without a symbol too, it uses the selected one |
| `:Ticker alerts` | List your price alerts; choosing one removes it |
| `:Ticker refresh` | Fetch everything now |
| `:checkhealth ticker` | Where the key was found, the feed's state, and which chart renderer is active |

Keys in the board: `1`–`6` or `H` / `L` pick the period, `h` / `l` move the crosshair, `Tab` / `S-Tab` change symbol, `m` switches between stocks and crypto, `a` sets a price alert, `A` lists them, `s` toggles the sidebar, `c` connects, `o` opens Alpaca's site for a key (on Stocks without one), `R` refreshes, `q` closes, and `?` shows or hides these hints.

Keys in the sidebar (after a click or `<C-w>l`; the selected row brightens while the sidebar has focus): `j` / `k` change symbol, `1`–`6` pick the period, `h` / `l` move the crosshair, `a` sets a price alert, `A` lists them, `m` switches between stocks and crypto, `Enter` opens the board, `q` closes, `Esc` goes back to your code, `?` shows the hints.

The key hints stay out of the way until you want them: press `?` or click the help button in the bottom-right corner. Each hint is also a button. The mouse works everywhere: hover the chart to inspect it, click cards, rows, periods and the Stocks / Crypto tabs.

## Price alerts

Press `a` on the selected symbol, in the board or the sidebar, and type a price (`190`) or a change from the price now (`+5%`, `-3%`). With the crosshair on the chart, the prompt starts with the price there. Or use `:Ticker alert NVDA 190`, which needs no open view and also works for symbols that aren't on your watchlist; `btc` is enough for `BTC/USD`.

An alert above the current price waits for a rise, one below it for a fall. While it waits, its symbol carries a bell and the chart a dashed line at its price. (Alerts too close together for a line each share one, marked `+1`.) When the price is reached:

- A popup appears in the top-right corner for 10 seconds, wherever you are in Neovim: `NVDA rose to 190.12`. It never takes your cursor. Click it to open the board on that symbol, or right-click to close it (Neovim 0.11 or newer). If this Neovim is in the background, the popup waits until you come back to it.
- The same text goes to the bottom line and `:messages`. With a notification plugin that replaces `vim.notify`, such as nvim-notify or noice, the alert shows there, in place of Ticker's popup.
- The symbol's bell rings (it turns bright) until you select the symbol and move on, in case you missed the popup.
- The alert is done. Each one fires once.

`A` or `:Ticker alerts` lists the waiting ones; choose one to remove it.

**How they are checked:** every 15 seconds for stocks and 5 for crypto (`refresh`), with one request for the symbols that have alerts, whether a view is open or not. With no alerts, nothing runs. For stocks, a price that touched the target between two checks counts too, from the last minute's high and low. Crypto alerts follow the price shown, the bid/ask midpoint.

**When they aren't:** stocks wait for market hours, and nothing is checked while Neovim is closed. The next time it starts, Ticker tells you if a price is already past your target. With lazy.nvim this needs `event = "VeryLazy"`; without it, checking starts when you first use Ticker.

Alerts are kept in `stdpath("state")/ticker/alerts.json` and shared by every Neovim you have open; only one of them shows the popup. They depend on your connection and a free price feed, so don't rely on them to protect a trade.

## Data and your key

Ticker never ships an API key. You use your own, as with AI plugins.

- **Crypto, no key needed:** live prices from Alpaca's public crypto data, around the clock.
- **Stocks, with your key:** your stock watchlist, live from Alpaca's free IEX feed. A free account at [app.alpaca.markets](https://app.alpaca.markets) works; paper-trading keys are enough.

With a key, the views open on stocks and you can switch to crypto and back any time (`m`, the tabs, or `:Ticker stocks` / `:Ticker crypto`). Set `market = "crypto"` to open on crypto instead. Without a key, they show crypto and the Stocks tab carries a lock. Clicking it (or `m`, or `:Ticker stocks`) shows your stock watchlist without prices and a card with three buttons: **Get a free key** opens Alpaca's site, **Enter my key** asks for it, and **Back to crypto** returns. Nothing asks for a key until you choose to enter one.
- **Simulated:** `provider = "sim"` for offline work and screenshots.

Ticker looks for a key in this order:

1. Environment variables `TICKER_ALPACA_KEY_ID` and `TICKER_ALPACA_SECRET` (Alpaca's own `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY` work too).
2. The macOS Keychain. To store the key there, run each line and paste the value when asked:
   ```sh
   security add-generic-password -s ticker.nvim -a alpaca-key-id -w
   security add-generic-password -s ticker.nvim -a alpaca-secret -w
   ```
3. `stdpath("data")/ticker/credentials.json`, which `:Ticker connect` writes. Ticker creates it readable only by you (mode 600) and refuses to read it if others can. Windows has no such permissions, so there the file is kept private by your profile folder, which by default only you and administrators can open.

**Which price you see:** for crypto, the midpoint between the best bid and ask. Alpaca's crypto venue is small, so a coin can go an hour without a trade, but its bid and ask follow the market all the time. For stocks, the last trade. Both are configurable (`price` below). The midpoint falls back to the last trade when there is no usable quote, and stocks always show the last trade outside market hours, so the close stays on screen overnight. Charts are always built from trades.

**How often it fetches:** crypto quotes every 5 seconds while a view is open; stock quotes every 15 seconds while the market is open and every 30 minutes while it is closed; nothing when no view is open, except the symbols with [price alerts](#price-alerts). The watchlist costs one request per update, the day's charts one request every 5 minutes, and each stock Ticker has no name for one request a month. Rate limits back off up to 5 minutes, and the header turns amber with the time of the last good update.

**What the free feed means:** IEX is one exchange, so prices can differ from the consolidated price by a few cents, and the volume shown is IEX's share only (labelled `VOLUME · IEX`). Index values aren't in the free tier, so the default watchlist uses the SPY and QQQ funds for the S&P 500 and Nasdaq 100.

## Configure

These are the defaults:

```lua
require("ticker").setup {
  provider = "auto", -- "auto": live prices from Alpaca; "sim": simulated prices
  market = "stocks",  -- what the views open on: "stocks" (with your key) or "crypto"
  stocks = { "SPY", "QQQ", "NVDA", "AAPL", "MSFT", "GOOGL", "AMZN", "META", "TSLA", "TSM", "AMD", "AVGO" },
  crypto = { "BTC/USD", "ETH/USD", "SOL/USD", "XRP/USD", "DOGE/USD", "LTC/USD",
             "AVAX/USD", "LINK/USD", "DOT/USD", "UNI/USD", "AAVE/USD", "BCH/USD" },
  alpaca = { feed = "iex" },                -- "sip" needs a paid plan
  price = { stocks = "trade", crypto = "mid" }, -- "mid": bid/ask midpoint, "trade": last trade; or one string for both
  refresh = { live = 15, crypto = 5, closed = 1800 }, -- seconds: stocks in session, crypto, stocks after hours
  renderer = "auto",                        -- "auto" | "blocks" | "kitty"
  icons = true,                             -- Nerd Font icons on the tabs, help button and hints; false for plain text
  hints = false,                            -- show the key hints when a view opens (? toggles them either way)
  colors = {},                              -- your own colours in place of the theme's (below)
  board = { max_width = 100 },
  sidebar = { width = 34, side = "right" },
}
```

A watchlist entry can carry a display name: `{ "SPY", name = "S&P 500" }`. Without one, a stock Ticker doesn't know by name gets its company's name from Alpaca, shortened to what people call it (MDB shows as MongoDB). It is looked up once and kept for a month. A symbol Alpaca doesn't list says so on its chart and in `:checkhealth ticker`.

**Colours:** Ticker draws with your colour scheme's green, red and blue (with NvChad, the base46 theme's). On a pastel theme, rises and falls can look washed out; set your own:

```lua
colors = { up = "#26a69a", down = "#ef5350", accent = "#42a5f5" },
```

`up` colours rises, `down` falls, and `accent` the selected symbol and period and the price at the crosshair. Each is `"#rrggbb"` or the name of a highlight group whose colour to use, such as `down = "DiagnosticError"`. Any you leave out follow the theme, and all of them follow it when you switch themes.

## Security and privacy

- Keys never appear in a process list, a URL or a log: curl reads the URL and headers from stdin.
- Requests are HTTPS only (`--proto =https`), with certificate checks on, to fixed Alpaca hosts.
- Text from the network is stripped of control characters before it is shown, and nothing from the network goes into a terminal escape sequence.
- Prices are cached under `stdpath("cache")/ticker` so views paint instantly; `:checkhealth ticker` never prints a key.

## Development

```sh
./tests/run.sh                                                           # unit, view and mouse tests, headless
nvim --headless --clean -l scripts/render.lua out.html sim               # render the views to HTML
nvim --headless --clean -l scripts/render.lua out.html crypto            # the same with live crypto prices
nvim --headless --clean -l scripts/render.lua out.html locked            # Stocks picked without a key
python3 scripts/glyphs.py JetBrainsMono-Light.ttf > lua/ticker/glyphs.lua  # the price's digit shapes
```

GitHub Actions runs the tests on every push and once a day, against Volt's latest commit with Neovim 0.10.4, the current release and nightly, so a change in Volt or Neovim that breaks Ticker shows up there first.

The renders lay each Kitty image over its placeholder cells, so pixel charts can be checked without Kitty. Design notes are in [docs/SPEC-v1.md](docs/SPEC-v1.md) and [docs/SPEC-v2.md](docs/SPEC-v2.md).

## License

GPL-3.0, the same as Volt.

The price's digit shapes come from [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) (`lua/ticker/glyphs.lua`), under the SIL Open Font License 1.1: see [licenses/JetBrainsMono-OFL.txt](licenses/JetBrainsMono-OFL.txt).
