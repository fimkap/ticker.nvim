-- Options and their defaults. require("ticker").setup(opts) merges yours over these.
local M = {}

-- stylua: ignore
M.defaults = {
  -- "auto": live prices from Alpaca: stocks with your key, crypto with or without one
  -- "sim":  simulated prices, for offline work and screenshots
  provider = "auto",

  -- what the views show first: "stocks" (with your key; crypto until you add one) or "crypto".
  -- Switch any time with m, the tabs above the watchlist, or :Ticker stocks / :Ticker crypto.
  market = "stocks",

  -- symbols for stocks mode; an entry can be a string or { "SPY", name = "S&P 500", info = "…" }
  stocks = { "SPY", "QQQ", "NVDA", "AAPL", "MSFT", "GOOGL", "AMZN", "META", "TSLA", "TSM", "AMD", "AVGO" },
  -- pairs for crypto (no key needed)
  crypto = {
    "BTC/USD", "ETH/USD", "SOL/USD", "XRP/USD", "DOGE/USD", "LTC/USD",
    "AVAX/USD", "LINK/USD", "DOT/USD", "UNI/USD", "AAVE/USD", "BCH/USD",
  },

  alpaca = { feed = "iex" }, -- "iex" is the free real-time feed; "sip" needs a paid plan

  -- The live price shown for each symbol:
  --   "mid":   halfway between the best bid and ask. It follows the market even when nothing trades,
  --            which matters on Alpaca's crypto venue, where a coin can go an hour without a trade.
  --   "trade": the last trade.
  -- "mid" falls back to the last trade when there is no usable quote, and stocks show the last trade
  -- outside market hours. A single string sets both: price = "trade".
  price = { stocks = "trade", crypto = "mid" },

  refresh = {
    live = 15,     -- seconds between stock quote updates while the market is open
    crypto = 5,    -- seconds between crypto quote updates (around the clock)
    closed = 1800, -- seconds between stock quote updates while the market is closed
  },

  -- "auto": pixel charts in terminals that speak the Kitty graphics protocol (Kitty, Ghostty), blocks elsewhere
  -- "blocks": always text blocks; "kitty": force pixels (if your terminal is not detected)
  renderer = "auto",

  -- Nerd Font icons on the market tabs, the help button and the key hints; false shows plain text instead
  icons = true,
  -- show the key hints when a view opens; either way ? or the help button toggles them
  hints = false,

  -- Colours in place of your theme's: up (rises), down (falls), accent (the selection, the price at the crosshair).
  -- Each is "#rrggbb" or a highlight group's name, whose foreground is used. Unset ones follow the theme.
  colors = {},

  board = { max_width = 100 },
  sidebar = { width = 34, side = "right" },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  opts = opts or {}
  local o = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)

  -- lists replace the defaults instead of being merged into them by index
  for _, k in ipairs { "stocks", "crypto" } do
    if opts[k] then
      o[k] = vim.deepcopy(opts[k])
    end
  end

  if type(o.price) ~= "table" then
    o.price = { stocks = o.price, crypto = o.price }
  end
  for _, k in ipairs { "stocks", "crypto" } do
    local v = o.price[k]
    if v ~= "mid" and v ~= "trade" then
      local default = M.defaults.price[k]
      if v ~= nil then
        vim.notify(
          ('ticker.nvim: price.%s must be "mid" or "trade", not %s; using "%s"'):format(k, vim.inspect(v), default),
          vim.log.levels.WARN
        )
      end
      o.price[k] = default
    end
  end

  if o.market ~= "stocks" and o.market ~= "crypto" then
    vim.notify(
      ('ticker.nvim: market must be "stocks" or "crypto", not %s; using "stocks"'):format(vim.inspect(o.market)),
      vim.log.levels.WARN
    )
    o.market = "stocks"
  end

  local colors = {}
  if type(o.colors) ~= "table" then
    vim.notify('ticker.nvim: colors must be a table like { up = "#26a69a" }', vim.log.levels.WARN)
  else
    for k, v in pairs(o.colors) do
      if k ~= "up" and k ~= "down" and k ~= "accent" then
        vim.notify(
          ("ticker.nvim: colors.%s is not a colour Ticker uses (up, down, accent)"):format(k),
          vim.log.levels.WARN
        )
      elseif type(v) ~= "string" or v == "" or (v:sub(1, 1) == "#" and not v:match "^#%x%x%x%x%x%x$") then
        vim.notify(
          ('ticker.nvim: colors.%s must be "#rrggbb" or a highlight group, not %s'):format(k, vim.inspect(v)),
          vim.log.levels.WARN
        )
      else
        colors[k] = v:lower():match "^#" and v:lower() or v
      end
    end
  end
  o.colors = colors

  -- protect the free tiers' rate limits
  o.refresh.live = math.max(5, tonumber(o.refresh.live) or 15)
  o.refresh.crypto = math.max(5, tonumber(o.refresh.crypto) or 5)
  o.refresh.closed = math.max(60, tonumber(o.refresh.closed) or 1800)
  o.sidebar.width = math.max(28, tonumber(o.sidebar.width) or 34)

  M.options = o
  return o
end

return M
