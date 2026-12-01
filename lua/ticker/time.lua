-- Time helpers: RFC 3339 parsing, New York market hours and locale-free labels.
local M = {}

local DAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- Days since 1970-01-01 for a calendar date (Howard Hinnant's algorithm), so no time zone gets involved.
local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

function M.utc(y, m, d, h, mi, s)
  return days_from_civil(y, m, d) * 86400 + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end

-- RFC 3339 → epoch seconds. Accepts `Z` or `±hh:mm`, with or without fractional seconds.
function M.parse(str)
  if type(str) ~= "string" then
    return nil
  end
  local y, mo, d, h, mi, s, rest = str:match "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$"
  if not y then
    return nil
  end
  local t = M.utc(tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(s))
  rest = rest:gsub("^%.%d+", "")
  local sign, oh, om = rest:match "^([+-])(%d%d):?(%d%d)$"
  if sign then
    local off = tonumber(oh) * 3600 + tonumber(om) * 60
    t = sign == "+" and t - off or t + off
  end
  return t
end

function M.iso(t)
  return os.date("!%Y-%m-%dT%H:%M:%SZ", t)
end

-- 0 = Sunday … 6 = Saturday, for a day number from days_from_civil
local function wday(days)
  return (days + 4) % 7
end

local function nth_sunday(y, m, n)
  local first = days_from_civil(y, m, 1)
  return first + (7 - wday(first)) % 7 + (n - 1) * 7
end

-- New York's offset from UTC at time t: −4 h in daylight saving time, −5 h otherwise.
-- DST runs from 2:00 on the second Sunday in March to 2:00 on the first Sunday in November.
function M.ny_offset(t)
  local y = tonumber(os.date("!%Y", t))
  local start = nth_sunday(y, 3, 2) * 86400 + 7 * 3600
  local stop = nth_sunday(y, 11, 1) * 86400 + 6 * 3600
  return (t >= start and t < stop) and -4 * 3600 or -5 * 3600
end

-- The regular session, 9:30–16:00 New York, on the New York calendar day containing t.
-- Returns open, close (epoch seconds) and the weekday (0 = Sunday).
function M.session(t)
  local off = M.ny_offset(t)
  local day = math.floor((t + off) / 86400)
  local midnight = day * 86400 - off
  return midnight + 9.5 * 3600, midnight + 16 * 3600, wday(day)
end

-- the New York calendar day number of t
function M.ny_day(t)
  return math.floor((t + M.ny_offset(t)) / 86400)
end

-- Date parts of t, in New York time or local time. os.date("*t") returns numbers, so labels don't depend on locale.
function M.parts(t, ny)
  return ny and os.date("!*t", t + M.ny_offset(t)) or os.date("*t", t)
end

-- stylua: ignore
function M.fmt(t, kind, ny)
  local d = M.parts(t, ny)
  local hm = ("%d:%02d"):format(d.hour, d.min)
  if kind == "hm" then return hm
  elseif kind == "wd" then return DAYS[d.wday]
  elseif kind == "wd_hm" then return DAYS[d.wday] .. " " .. hm
  elseif kind == "md" then return MONTHS[d.month] .. " " .. d.day
  elseif kind == "wd_md" then return DAYS[d.wday] .. ", " .. MONTHS[d.month] .. " " .. d.day
  elseif kind == "mon" then return MONTHS[d.month]
  elseif kind == "md_y" then return MONTHS[d.month] .. " " .. d.day .. ", " .. d.year
  elseif kind == "mon_y" then return MONTHS[d.month] .. " " .. d.year
  elseif kind == "year" then return tostring(d.year)
  end
  return hm
end

return M
