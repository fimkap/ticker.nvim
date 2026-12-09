-- Company names for stocks Ticker has none for, as Alpaca lists them, kept on disk: names rarely change, so each
-- symbol costs one request a month. A symbol Alpaca doesn't list is remembered for a day, in case it lists soon.
local M = {}

local TTL = { found = 30 * 86400, missing = 86400 }
local entries -- sym -> { t, name? } or { t, missing = true }

local function all()
  if not entries then
    entries = require("ticker.cache").load "names" or {}
  end
  return entries
end

-- `sym`'s entry while it is fresh: { name = "MongoDB" }, { missing = true }, or {} (listed, but with no name we can
-- use); nil when it is worth asking Alpaca.
function M.get(sym)
  local e = all()[sym]
  if type(e) ~= "table" or type(e.t) ~= "number" then
    return nil
  end
  if os.time() - e.t >= (e.missing and TTL.missing or TTL.found) then
    return nil
  end
  return { name = type(e.name) == "string" and e.name ~= "" and e.name or nil, missing = e.missing == true or nil }
end

-- Remember Alpaca's answer for `sym`: its listing ({ name }), or false when it doesn't list the symbol.
function M.put(sym, asset)
  all()[sym] = asset and { t = os.time(), name = asset.name } or { t = os.time(), missing = true }
  require("ticker.cache").save("names", all())
  return M.get(sym)
end

-- Forget what was read from disk (tests).
function M.reset()
  entries = nil
end

return M
