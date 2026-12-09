-- Names and descriptions for well-known symbols, and the starting values the simulator uses.
-- Providers' price endpoints carry no names, so this keeps the board readable without extra requests.
local M = {}

-- price, vol (daily volatility), drift (yearly), shares and volume only feed the simulator
-- stylua: ignore
M.known = {
  SPY   = { name = "S&P 500",    info = "ETF · SPDR S&P 500 Trust",      price = 681.20, vol = 0.009, drift = 0.10, volume = 71e6 },
  QQQ   = { name = "Nasdaq 100", info = "ETF · Invesco QQQ Trust",       price = 598.10, vol = 0.012, drift = 0.14, volume = 44e6 },
  NVDA  = { name = "NVIDIA",     info = "NASDAQ · Semiconductors",       price = 184.20, vol = 0.028, drift = 0.45, shares = 24.3e9, volume = 182e6 },
  AAPL  = { name = "Apple",      info = "NASDAQ · Consumer electronics", price = 231.10, vol = 0.014, drift = 0.12, shares = 14.9e9, volume = 54e6 },
  MSFT  = { name = "Microsoft",  info = "NASDAQ · Software",             price = 512.30, vol = 0.013, drift = 0.16, shares = 7.43e9, volume = 21e6 },
  GOOGL = { name = "Alphabet",   info = "NASDAQ · Internet services",    price = 251.60, vol = 0.017, drift = 0.18, shares = 12.1e9, volume = 33e6 },
  AMZN  = { name = "Amazon",     info = "NASDAQ · E-commerce and cloud", price = 228.40, vol = 0.018, drift = 0.15, shares = 10.7e9, volume = 41e6 },
  META  = { name = "Meta",       info = "NASDAQ · Social media",         price = 702.15, vol = 0.021, drift = 0.22, shares = 2.52e9, volume = 13e6 },
  TSLA  = { name = "Tesla",      info = "NASDAQ · Automotive and energy", price = 431.80, vol = 0.035, drift = 0.08, shares = 3.22e9, volume = 96e6 },
  TSM   = { name = "TSMC",       info = "NYSE · Semiconductors",         price = 298.70, vol = 0.022, drift = 0.30, shares = 5.19e9, volume = 15e6 },
  AMD   = { name = "AMD",        info = "NASDAQ · Semiconductors",       price = 241.90, vol = 0.032, drift = 0.25, shares = 1.62e9, volume = 48e6 },
  AVGO  = { name = "Broadcom",   info = "NASDAQ · Semiconductors",       price = 352.40, vol = 0.024, drift = 0.35, shares = 4.70e9, volume = 22e6 },

  ["BTC/USD"]  = { name = "Bitcoin" },
  ["ETH/USD"]  = { name = "Ethereum" },
  ["SOL/USD"]  = { name = "Solana" },
  ["XRP/USD"]  = { name = "XRP" },
  ["DOGE/USD"] = { name = "Dogecoin" },
  ["LTC/USD"]  = { name = "Litecoin" },
  ["AVAX/USD"] = { name = "Avalanche" },
  ["LINK/USD"] = { name = "Chainlink" },
  ["DOT/USD"]  = { name = "Polkadot" },
  ["UNI/USD"]  = { name = "Uniswap" },
  ["AAVE/USD"] = { name = "Aave" },
  ["BCH/USD"]  = { name = "Bitcoin Cash" },
  ["ADA/USD"]  = { name = "Cardano" },
}

-- What the views show for a symbol. `override` is the user's config entry, e.g. { "SPY", name = "S&P 500" }.
function M.info(sym, override)
  local k = M.known[sym] or {}
  local base, quote = sym:match "^([^/]+)/(.+)$"
  local o = type(override) == "table" and override or {}
  local function text(v)
    return type(v) == "string" and v ~= "" and v or nil
  end
  return {
    sym = sym,
    label = base or sym, -- BTC for BTC/USD
    name = text(o.name) or k.name or base or sym,
    info = text(o.info) or k.info or (quote and ("Crypto · " .. sym .. " · 24/7")) or "",
    kind = base and "crypto" or "stock",
    lookup = not (base or text(o.name) or k.name) or nil, -- a stock known only by its symbol: ask Alpaca its name
  }
end

return M
