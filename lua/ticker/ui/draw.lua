-- Shared drawing: the palette, highlight groups, layout helpers, block digits, sparklines and the area chart.
local api = vim.api
local mix = require("volt.color").mix

local M = {}

---------------------------------------------------------------- palette

local P = {}
local hl_cache = {}

local function hex(n)
  return n and string.format("#%06x", n) or nil
end

-- Colours from the current base46 theme, or from highlight groups when base46 isn't there.
function M.set_palette()
  local ok, c = pcall(dofile, (vim.g.base46_cache or "") .. "colors")

  if ok and type(c) == "table" and c.darker_black then
    P = {
      bg = c.darker_black,
      card = c.black2,
      card_hover = c.one_bg2,
      text = c.white,
      dim = c.light_grey,
      faint = c.grey,
      up = c.green,
      down = c.red,
      accent = c.blue,
      warn = c.yellow or c.orange,
    }
  else
    local lighten = require("volt.color").change_hex_lightness
    local function get(name, attr, fallback)
      return hex(api.nvim_get_hl(0, { name = name, link = false })[attr]) or fallback
    end
    local bg = get("Normal", "bg", "#1e1e2e")
    local comment = get("Comment", "fg", "#7f849c")
    P = {
      bg = lighten(bg, -3),
      card = lighten(bg, 4),
      card_hover = lighten(bg, 9),
      text = get("Normal", "fg", "#cdd6f4"),
      dim = comment,
      faint = lighten(comment, -18),
      up = get("Added", "fg", "#a6e3a1"),
      down = get("Removed", "fg", "#f38ba8"),
      accent = get("Function", "fg", "#89b4fa"),
      warn = get("DiagnosticWarn", "fg", "#f9e2af"),
    }
  end

  -- your own colours over the theme's (config `colors`)
  for k, v in pairs(require("ticker.config").options.colors or {}) do
    if v:sub(1, 1) == "#" then
      P[k] = v
    else
      P[k] = hex(api.nvim_get_hl(0, { name = v, link = false }).fg) or P[k]
    end
  end

  P.rule = mix(P.faint, P.bg, 45)
  P.selected = mix(P.accent, P.card, 84)
  P.selected_focus = mix(P.accent, P.card, 70) -- the sidebar's selected row while the sidebar has focus
  hl_cache = {}
  return P
end

function M.palette()
  if not P.bg then
    M.set_palette()
  end
  return P
end

-- A highlight group for fg/bg (bg defaults to the board), created on first use.
function M.hl(fg, bg, bold)
  bg = bg or P.bg
  local key = (fg or "-") .. bg .. (bold and "b" or "")
  local name = hl_cache[key]
  if not name then
    name = ("Ticker_%s_%s%s"):format(fg and fg:sub(2) or "none", bg:sub(2), bold and "_b" or "")
    api.nvim_set_hl(0, name, { fg = fg, bg = bg, bold = bold })
    hl_cache[key] = name
  end
  return name
end

-- colour c at opacity a over the background
function M.tint(c, a, bg)
  return mix(c, bg or P.bg, (1 - a) * 100)
end

M.mix = mix

-- The window highlights that make a Ticker window read as one surface (the border becomes a margin).
function M.window_hl(ns)
  api.nvim_set_hl(ns, "Normal", { bg = P.bg })
  api.nvim_set_hl(ns, "NormalNC", { bg = P.bg })
  api.nvim_set_hl(ns, "EndOfBuffer", { fg = P.bg, bg = P.bg })
  api.nvim_set_hl(ns, "FloatBorder", { fg = P.bg, bg = P.bg })
  api.nvim_set_hl(ns, "CursorLine", { bg = P.bg })
end

---------------------------------------------------------------- layout helpers

M.strw = api.nvim_strwidth

-- `s` in at most `w` columns, ending in "…" when it had to be cut
function M.clip(s, w)
  if M.strw(s) <= w then
    return s
  end
  local n = vim.fn.strchars(s)
  while n > 0 and M.strw(vim.fn.strcharpart(s, 0, n)) > w - 1 do
    n = n - 1
  end
  return w >= 1 and vim.fn.strcharpart(s, 0, n) .. "…" or ""
end

-- A symbol's name, bold, then its symbol when there is room and the name isn't just the symbol: within `w` columns.
function M.name_line(info, w, name_hl, sym_hl)
  local line = { { M.clip(info.name, w), name_hl } }
  if info.name ~= info.sym and M.strw(info.name) + 2 + M.strw(info.sym) <= w then
    line[2] = { "  " .. info.sym, sym_hl }
  end
  return line
end

function M.blank(n, bg)
  return { string.rep(" ", math.max(0, n)), M.hl(nil, bg) }
end

function M.width(chunks)
  local w = 0
  for _, c in ipairs(chunks) do
    w = w + M.strw(c[1])
  end
  return w
end

-- left chunks, a gap, right chunks: exactly w columns
function M.spread(left, right, w)
  local line = vim.list_extend({}, left)
  table.insert(line, M.blank(w - M.width(left) - M.width(right)))
  return vim.list_extend(line, right)
end

-- append a chunk, merging it into the previous one when they look and act the same
function M.push(line, txt, group, action)
  local last = line[#line]
  if last and last[2] == group and last[3] == action then
    last[1] = last[1] .. txt
  else
    line[#line + 1] = { txt, group, action }
  end
end

---------------------------------------------------------------- feed status

-- `● Live  14:32`, `○ Closed  Fri 16:00`, `⠹ Loading`, … The compact form drops the words.
-- `where` ({ view, section }) is where it is drawn, so the spinner can redraw it.
function M.status(store, compact, where)
  local hl, st = M.hl, store.status
  local now = require("ticker.time").fmt(os.time(), "hm")
  local function at(t)
    return t and require("ticker.time").fmt(t, os.date("%j", t) == os.date "%j" and "hm" or "wd_hm") or ""
  end

  if st.state == "live" then
    local dot = store.pulse and M.tint(P.up, 0.45) or P.up -- breathes with every update
    local word = store.provider.session and "Live" or (store.mode == "crypto" and "Live · 24/7" or "Live")
    return compact and { { "● ", hl(dot) }, { now, hl(P.dim) } }
      or { { "● ", hl(dot) }, { word .. "  ", hl(P.dim) }, { now, hl(P.text) } }
  elseif st.state == "closed" then
    return compact and { { "○ ", hl(P.faint) }, { at(st.as_of), hl(P.dim) } }
      or { { "○ ", hl(P.faint) }, { "Market closed  ", hl(P.dim) }, { at(st.as_of), hl(P.text) } }
  elseif st.state == "stale" then
    return compact and { { "● ", hl(P.warn) }, { at(st.as_of), hl(P.dim) } }
      or { { "● ", hl(P.warn) }, { "Stale  ", hl(P.dim) }, { at(st.as_of), hl(P.text) } }
  elseif st.state == "auth" then
    return compact and { { "● ", hl(P.down) }, { "key", hl(P.dim) } }
      or { { "● ", hl(P.down) }, { "Key rejected · :Ticker connect", hl(P.dim) } }
  elseif st.state == "locked" then
    return compact and { { "○ ", hl(P.faint) }, { now, hl(P.dim) } }
      or { { "○ ", hl(P.faint) }, { "Not connected  ", hl(P.dim) }, { now, hl(P.text) } }
  end
  local frame = require("ticker.ui.spinner").frame(where[1], where[2])
  return compact and { { frame .. " ", hl(P.accent) }, { "…", hl(P.dim) } }
    or { { frame .. " ", hl(P.accent) }, { "Loading", hl(P.dim) } }
end

---------------------------------------------------------------- block digits

-- stylua: ignore
local FONT = {
  ["0"] = { "█▀█", "█ █", "▀▀▀" }, ["1"] = { "▀█ ", " █ ", "▀▀▀" },
  ["2"] = { "▀▀█", "█▀▀", "▀▀▀" }, ["3"] = { "▀▀█", " ▀█", "▀▀▀" },
  ["4"] = { "█ █", "▀▀█", "  ▀" }, ["5"] = { "█▀▀", "▀▀█", "▀▀▀" },
  ["6"] = { "█▀▀", "█▀█", "▀▀▀" }, ["7"] = { "▀▀█", "  █", "  ▀" },
  ["8"] = { "█▀█", "█▀█", "▀▀▀" }, ["9"] = { "█▀█", "▀▀█", "▀▀▀" },
  ["."] = { " ", " ", "▀" },       ["-"] = { "   ", "▀▀▀", "   " },
}

function M.big(str)
  local rows = { {}, {}, {} }
  for ch in str:gmatch "." do
    local glyph = FONT[ch] or FONT["-"]
    for i = 1, 3 do
      table.insert(rows[i], glyph[i])
    end
  end
  return { table.concat(rows[1], " "), table.concat(rows[2], " "), table.concat(rows[3], " ") }
end

---------------------------------------------------------------- sparkline

M.EIGHTHS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

function M.spark(vals, n)
  local pts, lo, hi = {}, math.huge, -math.huge
  for k = 1, n do
    local v = vals[1 + math.floor((k - 1) * (#vals - 1) / math.max(1, n - 1) + 0.5)]
    pts[k] = v
    lo, hi = math.min(lo, v), math.max(hi, v)
  end
  local out = {}
  for k = 1, n do
    local f = hi > lo and (pts[k] - lo) / (hi - lo) or 0.5
    out[k] = M.EIGHTHS[1 + math.floor(f * 7 + 0.5)]
  end
  return table.concat(out)
end

---------------------------------------------------------------- the area chart

-- The value range a chart shows: the data and the reference line, with a little air above and more below.
function M.chart_range(v)
  local lo, hi = v.ref or math.huge, v.ref or -math.huge
  for i = 1, v.n do
    lo, hi = math.min(lo, v.vals[i]), math.max(hi, v.vals[i])
  end
  local span = hi - lo > 0 and hi - lo or math.abs(hi) * 0.01 + 1e-9
  return lo - span * 0.14, hi + span * 0.06
end

-- The lines for the alert prices `prices` on a chart `H` rows tall whose last price is `now`: row -> { price, more },
-- leaving out those beyond the chart's range. A row has room for one price label, so alerts less than a row apart
-- share the line of the one nearest to `now`, and `more` counts the others.
function M.alert_rows(prices, bot, top, H, now)
  local near = vim.tbl_filter(function(x)
    return x > bot and x < top
  end, prices or {})
  table.sort(near, function(a, b)
    return math.abs(a - now) < math.abs(b - now)
  end)
  local out = {}
  for _, x in ipairs(near) do
    local r = math.min(H, math.floor((top - x) / (top - bot) * H) + 1)
    local line = out[r]
    for _, other in pairs(out) do
      line = line or math.abs(x - other.price) < (top - bot) / H and other
    end
    if line then
      line.more = line.more + 1
    else
      out[r] = { price = x, more = 0 }
    end
  end
  return out
end

-- The price label on the right of chart row r: an alert's price on its line (with "+1" when it stands for another
-- one too), else the scale on the first, middle and last rows. `labels` is { w, fmt }, `cw` the chart's width.
function M.price_label(line, r, labels, cw, alert, bot, top, H)
  local x = alert and alert.price
    or (r == 1 or r == H or r == math.ceil(H / 2)) and bot + (top - bot) * ((H - r) + 0.5) / H
  if labels and x then
    local label, room = labels.fmt(x), labels.w - cw
    local more = alert and alert.more > 0 and " +" .. alert.more or ""
    if M.strw(label .. more) >= room then
      more = ""
    end
    M.push(line, string.rep(" ", room - M.strw(label .. more)), M.hl(nil))
    M.push(line, label, M.hl(alert and P.warn or P.dim))
    if more ~= "" then
      M.push(line, more, M.hl(P.dim))
    end
  end
end

-- H rows of an area chart drawn with eighth blocks.
-- o: { v = view or nil, H, cw, col = crosshair column, action, labels = { w, fmt } (price labels on the right),
--      alerts = prices to draw a line at,
--      message = text shown while there is no data, spinner = a spinner frame before it while loading }
function M.chart(o)
  local hl, push = M.hl, M.push
  local H, cw, v = o.H, o.cw, o.v
  local lines = {}
  local empty = hl(nil)

  if not v or v.n == 0 then
    local mid = math.ceil(H / 2)
    for r = 1, H do
      local line = {}
      local msg = r == mid and o.message or ""
      local spin = r == mid and o.spinner and o.spinner .. " " or ""
      local w = M.strw(spin .. msg)
      local pad = math.floor((cw - w) / 2)
      push(line, string.rep(" ", pad), empty, o.action)
      push(line, spin, hl(P.accent), o.action)
      push(line, msg, hl(P.faint), o.action)
      push(line, string.rep(" ", cw - pad - w), empty, o.action)
      lines[r] = line
    end
    return lines
  end

  local bot, top = M.chart_range(v)
  local units = H * 8
  local function level(x)
    return math.max(1, math.min(units, math.floor((x - bot) / (top - bot) * units + 0.5)))
  end

  local levels = {}
  for i = 1, v.n do
    levels[i] = level(v.vals[i])
  end

  local c = v.vals[v.n] >= (v.ref or v.vals[1]) and P.up or P.down
  local base_row = v.ref and H - math.floor((level(v.ref) - 1) / 8) or nil
  local dotted, hair = hl(P.rule), hl(P.dim)
  local alerts = M.alert_rows(o.alerts, bot, top, H, v.vals[v.n])
  local col = o.col

  for r = 1, H do
    -- the fill fades from the top row to the bottom row
    local a = 0.46 - 0.41 * (r - 1) / math.max(1, H - 1)
    -- the crosshair is a dotted column through the whole chart, over the fill too
    local body, body_hot = hl(nil, M.tint(c, a)), hl(P.dim, M.tint(c, a))
    -- the top cell of each column is the line itself
    local cap, cap_hot = hl(M.tint(c, 0.92)), hl(c)
    local below = (H - r) * 8
    local alert = alerts[r]
    local line = {}

    for i = 1, cw do
      local fill = i <= v.n and levels[i] - below or 0
      local hot = i == col
      if alert and not hot and (fill >= 8 or fill <= 0) then
        push(line, "┄", hl(M.tint(P.warn, 0.75), fill >= 8 and M.tint(c, a) or nil), o.action)
      elseif fill >= 8 then
        push(line, hot and "┊" or " ", hot and body_hot or body, o.action)
      elseif fill > 0 then
        push(line, M.EIGHTHS[fill], hot and cap_hot or cap, o.action)
      elseif hot then
        push(line, "┊", hair, o.action)
      elseif r == base_row then
        push(line, "┈", dotted, o.action)
      else
        push(line, " ", empty, o.action)
      end
    end

    M.price_label(line, r, o.labels, cw, alert, bot, top, H)
    lines[r] = line
  end
  return lines
end

-- One row of axis labels. marks: { { column, label, align = "left"|"right"|nil (centred) } }
function M.axis(cw, marks, group)
  local cells = {}
  for i = 1, cw do
    cells[i] = " "
  end
  local taken = 0
  for _, m in ipairs(marks) do
    local pos, label = m[1], m[2]
    local start = m.align == "left" and pos or m.align == "right" and pos - #label + 1 or pos - math.floor(#label / 2)
    start = math.max(1, math.min(cw - #label + 1, start))
    if start > taken then -- skip a label that would overlap the previous one
      for j = 1, #label do
        cells[start + j - 1] = label:sub(j, j)
      end
      taken = start + #label
    end
  end
  return { { table.concat(cells), group } }
end

return M
