-- ticker.nvim: a market board and sidebar for Neovim, built with Volt.
--   :Ticker            toggle the board
--   :Ticker sidebar    toggle the sidebar
--   :Ticker stocks     show stocks (with your key)
--   :Ticker crypto     show crypto (no key needed)
--   :Ticker connect    use your own Alpaca key for live stocks
--   :Ticker alert NVDA 190   tell you when a price is reached; :Ticker alerts lists them
local M = {}

function M.setup(opts)
  require("ticker.config").setup(opts)
  require("ticker.kitty").reset()
  require("ticker.state").hints = nil -- follow the `hints` option again
  local store = require "ticker.store"
  if store.running() then
    store.reload()
  elseif package.loaded["ticker.alerts"] then
    require("ticker.alerts").retry()
  end
end

local function probe_once()
  if M.probed then
    return
  end
  M.probed = true
  local kitty = require "ticker.kitty"
  if kitty.enabled() then
    kitty.probe()
  end
end

function M.open()
  probe_once()
  require("ticker.board").open()
end

function M.close()
  require("ticker.board").close()
end

function M.toggle()
  probe_once()
  require("ticker.board").toggle()
end

function M.sidebar()
  probe_once()
  require("ticker.sidebar").toggle()
end

function M.refresh()
  require("ticker.store").refresh_now()
end

-- Show "stocks" or "crypto", opening the board when no view is open.
function M.market(market)
  if require("ticker.store").set_market(market) and not require("ticker.store").running() then
    M.open()
  end
end

-- Ask for an Alpaca key, check it against the API, then save it readable only by you.
function M.connect()
  local keys = require "ticker.keys"
  local _, source = keys.alpaca()
  if source and source ~= "credentials file" then
    return vim.notify(
      ("ticker: using the Alpaca key from the %s. Change it there."):format(source),
      vim.log.levels.INFO
    )
  end

  -- straight to the prompt: you chose to enter a key, and lines printed above it would first stop at
  -- "Press ENTER". Where to get a key is on the Stocks card, in the README and in :help ticker.
  local id = vim.trim(vim.fn.inputsecret "Alpaca API key ID (Esc cancels): ")
  if id == "" then
    return vim.notify("ticker: cancelled", vim.log.levels.INFO)
  end
  local secret = vim.trim(vim.fn.inputsecret "Alpaca secret key: ")
  if secret == "" then
    return vim.notify("ticker: cancelled", vim.log.levels.INFO)
  end

  vim.notify("ticker: checking the key…", vim.log.levels.INFO)
  local provider = require("ticker.providers.alpaca").new(
    "stocks",
    { id = id, secret = secret },
    require("ticker.config").options.alpaca
  )
  provider:quotes({ "SPY" }, function(err)
    if err then
      local why = err.kind == "auth" and "Alpaca rejected the key"
        or err.kind == "net" and ("network error: " .. (err.msg or ""))
        or ("Alpaca answered " .. (err.status or err.kind))
      return vim.notify("ticker: not saved. " .. why, vim.log.levels.ERROR)
    end
    local path = keys.save_alpaca(id, secret)
    vim.notify(("ticker: connected. Key saved to %s (readable only by you)."):format(path), vim.log.levels.INFO)
    local store = require "ticker.store"
    store.market = "stocks" -- a new key is for stocks
    store.reload()
  end)
end

-- Remove the saved key and go back to crypto.
function M.disconnect()
  local keys = require "ticker.keys"
  local removed = keys.forget_alpaca()
  local _, source = keys.alpaca()
  if source then
    vim.notify(
      ("ticker: a key is still set in the %s; remove it there to disconnect."):format(source),
      vim.log.levels.WARN
    )
  elseif removed then
    vim.notify("ticker: key removed. Showing crypto.", vim.log.levels.INFO)
  end
  if not source then
    require("ticker.store").market = nil -- back to the default: crypto, as without a key
  end
  require("ticker.store").reload()
end

local commands = {
  board = M.toggle,
  sidebar = M.sidebar,
  connect = M.connect,
  disconnect = M.disconnect,
  refresh = M.refresh,
  stocks = function()
    M.market "stocks"
  end,
  crypto = function()
    M.market "crypto"
  end,
  alert = function(args)
    require("ticker.ui.alerts").command(args)
  end,
  alerts = function()
    require("ticker.ui.alerts").list()
  end,
}

function M.command(args)
  local name = args[1] or "board"
  local fn = commands[name]
  if not fn then
    return vim.notify("ticker: unknown subcommand " .. name, vim.log.levels.ERROR)
  end
  fn(vim.list_slice(args, 2))
end

-- The subcommands, or after `:Ticker alert` the watchlists' symbols.
function M.complete(lead, line)
  local words = vim.tbl_keys(commands)
  local before = line and line:match "^.-Ticker%s+(.*)$"
  if before and before:find "%s" then
    words = before:match "^alert%s+%S*$" and require("ticker.ui.alerts").symbols() or {}
    lead = lead:upper()
  end
  table.sort(words)
  return vim.tbl_filter(function(c)
    return c:find(lead, 1, true) == 1
  end, words)
end

return M
