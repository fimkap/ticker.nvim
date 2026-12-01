-- Number formatting. Decimals follow the size of the price, so a $0.06 coin and a $60,000 coin both read well.
local M = {}

local MINUS = "−"

function M.decimals(v)
  v = math.abs(v or 0)
  if v >= 1 or v == 0 then
    return 2
  elseif v >= 0.01 then
    return 4
  end
  return 6
end

-- 59,660.70 · 0.0593 · −1.20. `like` picks the decimals (pass the price when formatting a change).
function M.price(v, like)
  local s = string.format("%." .. M.decimals(like or v) .. "f", math.abs(v))
  local int, frac = s:match "^(%d+)(%.%d+)$"
  int = int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (v < 0 and MINUS or "") .. int .. frac
end

-- no thousands separators: for the block digits
function M.plain(v, like)
  return string.format("%." .. M.decimals(like or v) .. "f", v)
end

function M.change(d, like)
  return (d >= 0 and "+" or MINUS) .. M.price(math.abs(d), like)
end

function M.pct(p)
  return (p >= 0 and "+" or MINUS) .. string.format("%.2f%%", math.abs(p))
end

function M.big(n)
  for _, u in ipairs { { 1e12, "T" }, { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } } do
    if n >= u[1] then
      return string.format("%.2f%s", n / u[1], u[2])
    end
  end
  return string.format("%d", n)
end

return M
