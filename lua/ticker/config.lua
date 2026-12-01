-- Options and their defaults. require("ticker").setup(opts) merges yours over these.
local M = {}

-- stylua: ignore
M.defaults = {
  -- "auto": live stocks from Alpaca when your keys are found, otherwise a live crypto demo that needs no key
  -- "sim":  simulated prices, for offline work and screenshots
  provider = "auto",

  -- symbols for stocks mode; an entry can be a string or { "SPY", name = "S&P 500", info = "…" }
  stocks = { "SPY", "QQQ", "NVDA", "AAPL", "MSFT", "GOOGL", "AMZN", "META", "TSLA", "TSM", "AMD", "AVGO" },
  -- pairs for the keyless demo
  crypto = {
    "BTC/USD", "ETH/USD", "SOL/USD", "XRP/USD", "DOGE/USD", "LTC/USD",
    "AVAX/USD", "LINK/USD", "DOT/USD", "UNI/USD", "AAVE/USD", "BCH/USD",
  },

  alpaca = { feed = "iex" }, -- "iex" is the free real-time feed; "sip" needs a paid plan

  refresh = {
    live = 15,     -- seconds between quote updates while the market is open (crypto: always)
    closed = 1800, -- seconds between quote updates while the stock market is closed
  },

  -- "auto": pixel charts in terminals that speak the Kitty graphics protocol (Kitty, Ghostty), blocks elsewhere
  -- "blocks": always text blocks; "kitty": force pixels (if your terminal is not detected)
  renderer = "auto",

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

  -- protect the free tiers' rate limits
  o.refresh.live = math.max(5, tonumber(o.refresh.live) or 15)
  o.refresh.closed = math.max(60, tonumber(o.refresh.closed) or 1800)
  o.sidebar.width = math.max(28, tonumber(o.sidebar.width) or 34)

  M.options = o
  return o
end

return M
