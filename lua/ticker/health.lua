-- :checkhealth ticker
local M = {}

function M.check()
  local h = vim.health
  h.start "ticker.nvim"

  if vim.fn.has "nvim-0.10" == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error "Neovim 0.10 or newer is required"
  end

  if pcall(require, "volt") then
    h.ok "Volt is installed"
  else
    h.error("Volt is missing", { "Add nvzone/volt to the plugin's dependencies" })
  end

  if vim.fn.executable "curl" == 1 then
    h.ok "curl is available"
  else
    h.error("curl is missing", { "Ticker fetches prices with curl" })
  end

  h.start "ticker.nvim: data"
  local cfg = require("ticker.config").options
  local keys = require "ticker.keys"
  local creds, source, problem = keys.alpaca()
  if problem then
    h.warn(problem)
  end
  if cfg.provider == "sim" then
    h.ok 'provider = "sim": simulated prices'
  elseif creds then
    -- never print the key itself
    h.ok(("Alpaca key found in the %s: live stocks (%s feed) and crypto"):format(source, cfg.alpaca.feed))
  else
    h.info "No Alpaca key: live crypto only, which needs none"
    h.info "For stocks: :Ticker connect, or set TICKER_ALPACA_KEY_ID and TICKER_ALPACA_SECRET"
  end
  if creds and cfg.provider ~= "sim" then
    -- symbols that Alpaca said it doesn't list, when a view last looked them up
    local names, missing = require "ticker.names", {}
    for _, entry in ipairs(cfg.stocks) do
      local sym = type(entry) == "table" and entry[1] or entry
      local e = type(sym) == "string" and names.get(sym:upper())
      if e and e.missing then
        missing[#missing + 1] = sym:upper()
      end
    end
    if #missing > 0 then
      h.warn("Alpaca doesn't list " .. table.concat(missing, ", "), { "Check these symbols in your stocks list" })
    end
  end
  if cfg.provider ~= "sim" then
    for _, kind in ipairs(creds and { "stocks", "crypto" } or { "crypto" }) do
      local price = cfg.price[kind] == "mid" and "bid/ask midpoint" or "last trade"
      if kind == "stocks" and cfg.price.stocks == "mid" then
        price = price .. " in market hours, last trade otherwise"
      end
      local every = kind == "stocks" and cfg.refresh.live or cfg.refresh.crypto
      h.info(("Live %s price: %s, updated every %d s while a view is open"):format(kind, price, every))
    end
  end

  local store = require "ticker.store"
  if store.running() then
    local st = store.status
    local as_of = st.as_of and os.date("%H:%M:%S", st.as_of) or "never"
    local line = ("Feed: %s (mode %s), last update %s"):format(st.state, store.mode, as_of)
    if st.state == "live" or st.state == "closed" then
      h.ok(line)
    elseif st.state == "auth" then
      h.error(line, { "Alpaca rejected the key. Run :Ticker connect again, or :Ticker disconnect" })
    else
      h.warn(line .. (st.msg and (" — " .. st.msg) or ""))
    end
  else
    h.info "Feed is idle (no Ticker view is open)"
  end

  h.start "ticker.nvim: price alerts"
  local alerts = require "ticker.alerts"
  alerts.sync()
  local waiting = { stocks = {}, crypto = {}, sim = {} }
  for _, a in ipairs(alerts.waiting()) do
    table.insert(waiting[a.market], a.sym)
  end
  for _, market in ipairs { "stocks", "crypto", "sim" } do
    local syms, state = waiting[market], alerts.health(market)
    if #syms > 0 then
      local line = ("%d waiting on %s (%s)"):format(#syms, market, table.concat(vim.fn.uniq(syms), ", "))
      if market == "stocks" and not creds then
        h.warn(line .. ": not checked without a key", { "Run :Ticker connect" })
      elseif state.err then
        h.warn(("%s: the last check failed (%s)"):format(line, state.err))
      else
        h.ok(line .. (state.ok and (", last checked " .. os.date("%H:%M:%S", state.ok)) or ", not checked yet"))
      end
    end
  end
  if #alerts.waiting() == 0 then
    h.info "None set. Press a on a symbol, or :Ticker alert NVDA 190"
  end

  h.start "ticker.nvim: charts"
  local kitty = require "ticker.kitty"
  if kitty.enabled() then
    local cw, ch = kitty.cell_size()
    h.ok("Pixel charts (Kitty graphics) via " .. kitty.why())
    if kitty.cell_source then
      h.ok(("Cell size %g×%g px, read from %s"):format(cw, ch, kitty.cell_source))
    else
      h.warn(
        "Cell size unknown (the UI's terminal can't be read), guessed as 10×20 px",
        { "Charts are drawn at that resolution and may look soft or slightly letterboxed" }
      )
    end
    if kitty.probe_result then
      local report = kitty.probe_result == "OK" and h.ok or h.info
      report("Terminal's answer to the graphics query: " .. kitty.probe_result)
    end
    if not require("ticker.zlib").available() then
      h.warn "zlib not found: images are sent uncompressed"
    end
  else
    h.info("Text block charts: " .. kitty.why())
  end
end

return M
