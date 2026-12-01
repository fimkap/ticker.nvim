# Ticker — a Volt market board

A floating market board for Neovim, built on [Volt](https://github.com/nvzone/volt).
It exists to show what Volt can look like when the design is taken seriously.
All prices are simulated.

This describes v1 as built. The next version (pinned views, real data, configuration, Kitty graphics) is proposed in `SPEC-v2.md`.

## Design language (taken from Minty, Typr, Timerly and the theme picker)

| Trait | How the NvChad plugins do it | What Ticker does |
|---|---|---|
| No visible frame | Floats use `border = "single"` but colour the border the same as the background, so it only adds padding | Same: the border becomes a one-cell margin |
| Depth by background, not lines | Main window on `darker_black`, secondary areas on `black2`, pills on `one_bg2` | Board on `darker_black`, cards on `black2`, hovered card on `one_bg2` |
| Colour only for meaning | Text is `Normal`; labels `light_grey`; structure `grey`; accents green/red/blue | Up = green, down = red, selection = blue; everything else is greyscale |
| Tinted pills | Typr: `bg = mix(colour, bg, 80)`, `fg = colour` | The price-change badge and the selected period |
| Gradients from one colour | Typr shades a colour at 10/40/60/80 % into the background | The chart's area fill fades from the line colour into the background |
| Quiet rules | Separators are thin and use `LineNr` | One faint rule between the quote and the watchlist; a dotted reference line in the chart |
| Big type | Timerly draws the clock in block digits | The price is drawn in 3-row block digits |
| Hover feedback | Buttons change colour on hover, nothing moves | Cards, periods and chart columns respond to hover |
| Backdrop | Typr dims the editor behind its stats window | A dim backdrop behind the board |

## Layout

The window is centred, up to 100 columns wide and as tall as needed (it shrinks the chart on short terminals).

```
 Anthropic  ANTH                                                     ● Live  14:32
 Private · Artificial intelligence

 █▀█ ▀█  ▀▀█   ▀▀█ █▀█   ▲ 12.44  +3.11%
 █▀▀  █  █▀▀    ▀█ █▀█   USD · Past day
 ▀   ▀▀▀ ▀▀▀ ▀ ▀▀▀ ▀▀▀

 ▁▂▃▃▄▅▅▆▇▇▆▆▅▆▇██▇▆▇██████▇▆▅▅▆▇████▇                                    415.90
 ███████████████████████████████████████▇▆▅▆▇██▇▆▅▄▃▃▄▅▆▇██▇▆▅▄▃▂▂▃▄▅▆▇   407.00
 ┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
 ████████████████████████████████████████████████████████████████████   398.10
 9:30          11:00          12:30          14:00          15:30

 1D            5D            1M            6M            1Y            5Y
 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━●──────────────◦──────────────◦──────────────◦

 OPEN          HIGH · 1D      LOW · 1D       VOLUME         MKT CAP
 401.20        415.90         398.10         12.4M          —

 Watchlist
 ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐
 │ SPX       +0.42% │  │ ANTH      +3.11% │  │ NVDA      −1.20% │  │ AAPL      +0.80% │
 │ 6,812.40 ▂▃▅▄▆▇█ │  │ 412.38   ▁▂▃▅▆▇█ │  │ 184.20   █▇▆▅▄▃▂ │  │ 231.10   ▃▄▄▅▆▆▇ │
 └──────────────────┘  └──────────────────┘  └──────────────────┘  └──────────────────┘
 … three rows of four

 1–6 period  ·  h l inspect  ·  ⇥ next  ·  q close                       simulated data
```

The cards are filled background rectangles, not boxes: the frame lines above only mark their extent.

### Quote (top)

- **Header:** company name (bold), symbol (dim), and on the right `● Live` and the time. The dot dims and brightens with each tick. Second line: exchange and sector, dim.
- **Price:** the last price in block digits. On the right, a tinted green or red badge with an arrow, the change and the percentage for the selected period (`▲ 5.68   1.40%`, no signs since the arrow carries them), and a caption (`USD · Past day`).
- **Inspecting:** while the mouse is over the chart, or after `h`/`l`, the big number turns blue and shows the price under the crosshair. The badge shows the change from the start of the period, and the caption shows the time.
- **Chart:** an area chart drawn with eighth-blocks (`▁`…`█`), one column per data point, so the top edge is smooth to 1/8 of a row.
  - The top cell of each column is the line, at 92 % of the line colour. The fill below fades from 46 % to 5 %, from the top row to the bottom.
  - The chart is green if the period ended higher than it started, red otherwise.
  - A dotted line marks the starting value.
  - Three price labels on the right, and time labels underneath. For 1D the labels are the whole hours of the 9:30–16:00 session; other periods get five evenly spaced dates.
  - The crosshair column shows a faint vertical line above the area and a brighter fill below it.
- **Period slider:** six stops: 1D, 5D, 1M, 6M, 1Y and 5Y. The track up to the selected stop is a heavy blue line ending in a knob; the rest is faint. Clicking anywhere on the track snaps to the nearest stop; the labels are clickable too and brighten on hover.
- **Stats:** five columns of a faint uppercase label above a value: Open, High and Low for the selected period, Volume and Market cap. Indices show `—` for market cap; private companies show `Private`.

### Watchlist (bottom)

- Twelve cards in three rows of four: S&P 500, Nasdaq 100, Anthropic, NVIDIA, Apple, Microsoft, Alphabet, Amazon, Meta, Tesla, TSMC and AMD.
- Each card is a `black2` rectangle with one cell of padding:
  - Line 1: the symbol (bold) and the day's change, right-aligned, in green or red.
  - Line 2: the price and an 8-column sparkline of the day. On narrow cards the sparkline shrinks, and disappears below 3 columns.
- **States:**
  - Hover: a lighter card.
  - Selected (shown above): a soft blue tint and a blue symbol.
  - Tick: the price turns green or red for a moment when it moves.
- Clicking a card shows it in the quote area.
- When the chart would get fewer than 8 rows, the cards drop their padding rows to give it room.

### Size

- Width: up to 100 columns; the cards share the width four to a row.
- Height: the chart takes what is left, from 4 to 14 rows.
- Minimum: 80 columns, with 16-column cards, and about 35 lines. On a smaller editor `:Ticker` shows a warning instead of opening.

### Footer

Key hints in dim text, and `simulated data` on the right.

## Behaviour

- **Opening:** `:Ticker` or `<leader>tk`. It opens on 1D, showing Anthropic the first time and the last company you picked after that.
- **Data:**
  - Each symbol has a base price, a daily volatility and a share count.
  - Each period's series is a seeded random walk with some momentum, generated backwards from the current price, so every period ends at the same last price. Periods longer than 5D use calmer steps, so the yearly drift shows.
  - The same symbol always draws the same history.
- **Live ticks:** every 2 s each price moves a little, with a gentle pull back towards its starting price. The last point of every series follows it, and the board redraws. The timer stops when the board closes.
- **Keys:**

  | Key | Action |
  |---|---|
  | `1`–`6`, `H` / `L` | Choose a period (`H` and `L` step back and forward) |
  | `h` `l`, `←` `→` | Move the crosshair |
  | `0` / `$` | Move the crosshair to the start or end |
  | `<Esc>` | Clear the crosshair; with no crosshair, close |
  | `<Tab>` / `<S-Tab>`, `]` / `[` | Next or previous company |
  | `q` | Close |

- **Mouse:** hover the chart to inspect; click cards, periods and the track.
- **Theme:** all colours come from the current base46 theme (or from the highlight groups when base46 isn't present) and are read when the board opens.

## Code

| File | Contents |
|---|---|
| `lua/ticker/init.lua` | Sizing, window, backdrop, keys, timer, open and close |
| `lua/ticker/state.lua` | The selected symbol and period, the crosshair, and the tick flashes |
| `lua/ticker/data.lua` | Symbols, the seeded generator, series, ticks and number formatting |
| `lua/ticker/ui.lua` | Highlights, block digits, the chart, the slider, cards and the Volt layout |

**Volt constraint:** a section's height is fixed when the board opens, so every section always returns the same number of lines. The chart height and the card padding are chosen at open time.
