-- The board: a centred float with one symbol's chart and details above a grid of cards.
local api = vim.api
local volt = require "volt"
local S = require "ticker.state"
local store = require "ticker.store"
local draw = require "ticker.ui.draw"
local chart = require "ticker.ui.chart"
local price = require "ticker.ui.price"
local ui = require "ticker.ui"
local cursor = require "ticker.ui.cursor"
local alerts = require "ticker.ui.alerts"
local fmt = require "ticker.format"
local cfg = require "ticker.config"

local M = {}
local B = S.board
local hl, push, spread, blank, strw = draw.hl, draw.push, draw.spread, draw.blank, draw.strw

local function valid()
  return B.buf and api.nvim_buf_is_valid(B.buf) and B.win and api.nvim_win_is_valid(B.win)
end
M.is_open = valid

function M.redraw(what)
  if not valid() then
    return
  end
  what = what or {}
  if what.flash then
    volt.redraw(B.buf, { "quote", "grid" })
  else
    volt.redraw(B.buf, "all")
  end
end

-- Redraw only these sections (the spinner's frames).
function M.redraw_sections(names)
  if valid() then
    volt.redraw(B.buf, names)
  end
end

---------------------------------------------------------------- state helpers

local function view()
  return store.view(S.sym, S.period, B.cw)
end

-- the crosshair column: the mouse while it is over the chart, else the keyboard cursor
local function cross(v)
  local col = vim.g.nvmark_hovered == "chart" and B.hover_col or B.cursor
  if col and v then
    return math.max(1, math.min(v.n, col))
  end
end

---------------------------------------------------------------- header

-- The name, symbol and alerts; the feed's state on the right.
function M.header()
  local P = draw.palette()
  local right = draw.status(store, false, { "ticker.board", "header" })
  local room = B.w - draw.width(right) - 2
  local left = draw.name_line(store.info[S.sym], room, hl(P.text, nil, true), hl(P.dim))
  local note = alerts.note(S.sym, room - draw.width(left) - 3)
  if #note > 0 then
    left[#left + 1] = { "   ", hl(nil) }
    vim.list_extend(left, note)
  end
  if store.mode == "locked" then
    left = { { "Stocks", hl(P.text, nil, true) }, { ("  %d in your watchlist"):format(#store.list), hl(P.dim) } }
  end
  return { spread(left, right, B.w), {} }
end

---------------------------------------------------------------- price

-- The price, then how much it moved: at the crosshair, the price and move up to that point.
-- The price flashes green or red for a moment when it ticks.
function M.quote()
  local P = draw.palette()
  local v = view()
  local q = store.quotes[S.sym]
  local col = v and cross(v)
  local val = v and (col and v.vals[col] or v.vals[v.n]) or (q and q.price)
  local flash = not col and store.flash[S.sym]
  local color = col and P.accent or flash == "up" and P.up or flash == "down" and P.down or (val and P.text or P.faint)

  local lines =
    price.lines { owner = "board", val = val, color = color, width = B.w, rows = B.price_rows, unit = "USD" }
  lines[#lines + 1] = v and ui.change_line(v, col, B.w) or {}
  lines[#lines + 1] = {}
  return lines
end

---------------------------------------------------------------- chart

local chart_action = {
  hover = {
    id = "chart",
    redraw = { "quote", "chart" },
    callback = function()
      B.hover_col = math.max(1, math.min(B.cw, vim.fn.getmousepos().column - B.xpad))
    end,
  },
  click = function()
    B.cursor = B.hover_col
  end,
}

local function axis_marks(v, cw)
  local marks = {}
  local per = store.periods[S.period]
  if v.session then
    -- the stock session: label the whole hours at their clock positions
    local open, close = v.session[1], v.session[2]
    for h = 10, 15 do
      local pos = 1 + math.floor(((h - 9.5) * 3600) / (close - open) * (cw - 1) + 0.5)
      marks[#marks + 1] = { pos, h .. ":00" }
    end
  elseif per.key == "1D" and v.n > 1 then
    -- 24 hours of crypto: every six hours on the clock
    local t0, t1 = v.times[1], v.times[v.n]
    local d = os.date("*t", t0)
    local T = t0 - d.min * 60 - d.sec + 3600
    while T <= t1 do
      if os.date("*t", T).hour % 6 == 0 then
        local pos = 1 + math.floor((T - t0) / (t1 - t0) * (v.n - 1) + 0.5)
        marks[#marks + 1] = { pos, store.time_label(T, "hm") }
      end
      T = T + 3600
    end
  else
    for k = 0, 4 do
      local i = 1 + math.floor(k * (v.n - 1) / 4 + 0.5)
      marks[#marks + 1] =
        { i, store.time_label(v.times[i], per.axis), align = k == 0 and "left" or k == 4 and "right" or nil }
    end
  end
  return marks
end

function M.chart()
  local P = draw.palette()
  local v = view()
  local like = store.quotes[S.sym] and store.quotes[S.sym].price
  local message, spinner
  if not (v and v.n > 0) then
    message, spinner = store.empty_chart(S.sym, S.period, "ticker.board", true)
  end
  local lines = chart.lines("board", {
    v = v,
    H = B.H,
    cw = B.cw,
    col = cross(v),
    action = chart_action,
    message = message,
    spinner = spinner,
    alerts = alerts.prices(S.sym),
    labels = {
      w = B.w,
      fmt = function(x)
        return fmt.price(x, like or x)
      end,
    },
  })
  lines[#lines + 1] = v and draw.axis(B.cw, axis_marks(v, B.cw), hl(P.faint)) or {}
  lines[#lines + 1] = {}
  return lines
end

---------------------------------------------------------------- period slider

local period_actions = {}
for k = 1, #store.periods do
  period_actions[k] = {
    click = function()
      ui.set_period(k)
    end,
    hover = { id = "period" .. k, redraw = "slider" },
  }
end

function M.slider()
  local P = draw.palette()
  local n, cw = #store.periods, B.cw
  local pos = {}
  for k = 1, n do
    pos[k] = 1 + math.floor((k - 1) * (cw - 1) / (n - 1) + 0.5)
  end

  local function nearest(x)
    local best, dist = 1, math.huge
    for k = 1, n do
      if math.abs(pos[k] - x) < dist then
        best, dist = k, math.abs(pos[k] - x)
      end
    end
    return best
  end

  local hovered = vim.g.nvmark_hovered
  local active = S.period

  -- labels, centred on their stops (the outer two are flush with the ends)
  local labels, col = {}, 1
  for k = 1, n do
    local label = store.periods[k].key
    local start = k == 1 and 1 or k == n and cw - #label + 1 or pos[k] - math.floor(#label / 2)
    local group = k == active and hl(P.accent, nil, true) or hovered == "period" .. k and hl(P.text) or hl(P.dim)
    push(labels, string.rep(" ", start - col), hl(nil))
    push(labels, label, group, period_actions[k])
    col = start + #label
  end

  -- the track: heavy and blue up to the knob, faint after it
  local track = {}
  for x = 1, cw do
    local k = nearest(x)
    local lit = hovered == "period" .. k and x > pos[active]
    if x < pos[active] then
      push(track, "━", hl(P.accent), period_actions[k])
    elseif x == pos[active] then
      push(track, "●", hl(P.accent), period_actions[k])
    elseif x == pos[k] then
      push(track, "◦", lit and hl(P.text) or hl(P.dim), period_actions[k])
    else
      push(track, "─", lit and hl(P.dim) or hl(P.faint), period_actions[k])
    end
  end

  return { labels, track, {} }
end

---------------------------------------------------------------- stats

function M.stats()
  local P = draw.palette()
  local items = store.stats(S.sym, S.period, view())
  local colw = math.floor(B.w / #items)
  local labels, values = {}, {}
  for i, item in ipairs(items) do
    local fill = i < #items and colw or 0
    push(labels, item[1], hl(P.faint))
    push(labels, string.rep(" ", math.max(1, fill - strw(item[1]))), hl(nil))
    push(values, item[2], hl(P.text))
    push(values, string.rep(" ", math.max(1, fill - strw(item[2]))), hl(nil))
  end
  return { labels, values, {} }
end

---------------------------------------------------------------- watchlist

local tab_actions = {}
local function tab_action(market)
  tab_actions[market] = tab_actions[market]
    or {
      click = function()
        store.set_market(market)
      end,
      hover = { id = "tab_" .. market, redraw = "title" },
    }
  return tab_actions[market]
end

-- The market tabs, then a rule with an accent bar under the one shown
function M.title()
  local tabs, at, w = ui.market_tabs(tab_action, "Watchlist")
  return { tabs, ui.tab_rule(at, w, B.w) }
end

local card_actions = {}
local function card_action(sym)
  card_actions[sym] = card_actions[sym]
    or {
      click = function()
        ui.select(sym)
      end,
      hover = { id = "card_" .. sym, redraw = "grid" },
    }
  return card_actions[sym]
end

-- The width of the cards' small charts: what the widest name, price and change leave, at most 10 columns.
-- Returns each card's chart (nil for a card that shows a text sparkline instead).
local function card_charts()
  if store.mode == "locked" then
    return {}
  end
  local textw = 7 -- "−10.00%"
  for _, sym in ipairs(store.list) do
    local q = store.quotes[sym]
    local _, pct = store.day_change(sym)
    local bell = alerts.bell(sym)
    textw = math.max(textw, strw(store.info[sym].label) + (bell and strw(bell) + 1 or 0))
    textw = math.max(textw, strw(q and fmt.price(q.price) or "—"))
    textw = math.max(textw, pct and strw(fmt.pct(pct)) or 0)
  end
  local cols = math.min(10, B.card_w - 4 - textw - 2)
  local charts = {}
  if cols >= 5 then
    for _, sym in ipairs(store.list) do
      local cells, fg = chart.mini("board", sym, cols, 3, true)
      charts[sym] = cells and { cells = cells, fg = fg }
    end
  end
  return charts
end

-- One line of a card: "pad", or line 1 (the symbol), 2 (the price) or 3 (the day's change). On the right, the
-- day's chart in pixels across all three lines, or a text sparkline beside the price. While stocks wait for a
-- key, the cards are a quiet preview: your symbols, no prices, nothing to click.
local function card_line(sym, kind, charts)
  local P = draw.palette()
  local locked = store.mode == "locked"
  local act = not locked and card_action(sym) or nil
  local selected = not locked and S.sym == sym
  local bg = selected and P.selected or act and vim.g.nvmark_hovered == "card_" .. sym and P.card_hover or P.card
  local w = B.card_w

  if kind == "pad" then
    return { { string.rep(" ", w), hl(nil, bg), act } }
  end

  local info, q = store.info[sym], store.quotes[sym]
  local d, pct = store.day_change(sym)
  local c = d and (d >= 0 and P.up or P.down) or P.faint
  local left
  local bell = { "", hl(nil, bg), act }
  if kind == 1 then
    left = { info.label, hl(selected and P.accent or locked and P.dim or P.text, bg, true), act }
    local icon, color = alerts.bell(sym)
    if icon then
      bell = { " " .. icon, hl(color, bg), act }
    end
  elseif kind == 2 then
    local flash = store.flash[sym]
    local price_fg = flash == "up" and P.up or flash == "down" and P.down or P.text
    left = { q and fmt.price(q.price) or "—", hl(q and price_fg or P.faint, bg), act }
  else
    left = { pct and fmt.pct(pct) or "", hl(c, bg), act }
  end

  local right = { "", hl(nil, bg), act }
  local mini = charts[sym]
  if mini then
    right = { mini.cells[kind], hl(mini.fg, bg), act }
  elseif kind == 2 then
    -- up to 8 columns of sparkline, fewer on narrow cards
    local room = math.min(8, w - 4 - strw(left[1]) - 1)
    local series = store.day_series(sym)
    right = { room >= 3 and series and draw.spark(series, room) or "", hl(draw.mix(c, bg, 25), bg), act }
  end

  local inner = w - 4
  return {
    { "  ", hl(nil, bg), act },
    left,
    bell,
    { string.rep(" ", math.max(0, inner - strw(left[1]) - strw(bell[1]) - strw(right[1]))), hl(nil, bg), act },
    right,
    { "  ", hl(nil, bg), act },
  }
end

function M.grid()
  local kinds = B.compact and { 1, 2, 3 } or { "pad", 1, 2, 3, "pad" }
  local charts = card_charts()
  local cols = 4
  local rows = math.ceil(#store.list / cols)
  local lines = {}

  for row = 0, rows - 1 do
    for _, kind in ipairs(kinds) do
      local line = {}
      for c = 1, cols do
        local sym = store.list[row * cols + c]
        if sym then
          if c > 1 then
            table.insert(line, blank(B.gap))
          end
          vim.list_extend(line, card_line(sym, kind, charts))
        end
      end
      table.insert(lines, line)
    end
    if row < rows - 1 then
      table.insert(lines, {})
    end
  end
  return lines
end

---------------------------------------------------------------- connect

local connect_actions = {}
for _, b in ipairs(ui.connect_card.buttons) do
  connect_actions[b.id] = { click = ui.connect_runs[b.id], hover = { id = "connect_" .. b.id, redraw = "connect" } }
end

-- The buttons as chips in a row, `rows` tall (1 or 3), `pad` columns inside each end, `gap` columns apart.
local function chips(rows, pad, gap)
  local P = draw.palette()
  local lines = {}
  for r = 1, rows do
    lines[r] = {}
  end
  local label_row = rows == 3 and 2 or 1
  for i, b in ipairs(ui.connect_card.buttons) do
    local act = connect_actions[b.id]
    local bg = vim.g.nvmark_hovered == act.hover.id and P.card_hover or P.card
    local icon, label = ui.button_label(b)
    local content = { { string.rep(" ", pad), hl(nil, bg), act } }
    if icon then
      content[#content + 1] = { icon, hl(P.accent, bg), act }
    end
    content[#content + 1] = { label, hl(P.text, bg, true), act }
    content[#content + 1] = { "  " .. b.key, hl(P.dim, bg), act }
    content[#content + 1] = { string.rep(" ", pad), hl(nil, bg), act }
    local cw = draw.width(content)
    for r = 1, rows do
      if i > 1 then
        lines[r][#lines[r] + 1] = { string.rep(" ", gap), hl(nil) }
      end
      if r == label_row then
        vim.list_extend(lines[r], content)
      else
        lines[r][#lines[r] + 1] = { string.rep(" ", cw), hl(nil, bg), act }
      end
    end
  end
  return lines
end

-- In place of the price, chart, periods and stats while stocks wait for a key: what's needed and three buttons,
-- centred in the same height, so the board keeps its size when you switch tabs.
function M.connect()
  local P = draw.palette()
  local card = ui.connect_card
  local height = B.price_rows + B.H + 10 -- quote (price, change, blank), chart (+ axis, blank), slider 3, stats 3

  local function centre(chunks)
    local line = { { string.rep(" ", math.max(0, math.floor((B.w - draw.width(chunks)) / 2))), hl(nil) } }
    vim.list_extend(line, chunks)
    return line
  end

  local body = {}
  local lock = require("ticker.ui.hints").icon "lock"
  if lock then
    body[#body + 1] = centre { { vim.trim(lock), hl(P.accent) } }
    body[#body + 1] = {}
  end
  body[#body + 1] = centre { { card.title, hl(P.text, nil, true) } }
  body[#body + 1] = centre { { card.note, hl(P.dim) } }
  body[#body + 1] = {}
  -- roomy chips where they fit, tighter ones on a narrow board
  local row = chips(3, 2, 3)
  if draw.width(row[1]) > B.w then
    row = chips(3, 1, 2)
  end
  for _, line in ipairs(row) do
    body[#body + 1] = centre(line)
  end

  local lines = {}
  for _ = 1, math.max(0, math.floor((height - #body) / 2)) do
    lines[#lines + 1] = {}
  end
  vim.list_extend(lines, body)
  while #lines < height do
    lines[#lines + 1] = {}
  end
  return lines
end

---------------------------------------------------------------- footer

-- run after Volt's key handler returns: for actions that open or close windows
local function later(fn)
  return function()
    vim.schedule(fn)
  end
end

local function toggle_inspect()
  local v = view()
  if v then
    B.cursor = not B.cursor and v.n or nil
    volt.redraw(B.buf, { "quote", "chart" })
  end
end

local function set_alert()
  local v = view()
  ui.set_alert(v, cross(v))
end

-- the hints in display order; `keep` ranks them: the lowest go first when the line is short
-- stylua: ignore
local HINTS = {
  { icon = "period",  key = "1-6", label = "period",  keep = 5, run = function() ui.set_period(S.period % #store.periods + 1) end, data = true },
  { icon = "inspect", key = "h l", label = "inspect", keep = 3, run = toggle_inspect, data = true },
  { icon = "next",    key = "⇥",   label = "next",    keep = 4, run = function() ui.cycle(1) end, data = true },
  { icon = "alert",   key = "a",   label = "alert",   keep = 4, run = later(set_alert), data = true },
  { icon = "list",    key = "A",   label = "alert list", keep = 1, run = later(alerts.list), data = true },
  { icon = "market",  key = "m",   label = "market",  keep = 2, run = function() store.toggle_market() end, live = true },
  { icon = "sidebar", key = "s",   label = "sidebar", keep = 2, run = later(function() require("ticker.sidebar").toggle() end) },
  { icon = "connect", key = "c",   label = "connect", keep = 1, run = later(function() require("ticker").connect() end), keyless = true },
  { icon = "refresh", key = "R",   label = "refresh", keep = 0, run = function() store.refresh_now() end, data = true },
  { icon = "close",   key = "q",   label = "close",   keep = 6, run = later(function() M.close() end) },
}
local hint_actions = {}
for _, h in ipairs(HINTS) do
  hint_actions[h.label] = { click = h.run, hover = { id = "hint_" .. h.label, redraw = "footer" } }
end
local help_action = {
  click = function()
    require("ticker.ui.hints").toggle()
  end,
  hover = { id = "help", redraw = "footer" },
}

-- The data source and a help button; the button (or ?) swaps the source for the key hints.
function M.footer()
  local P = draw.palette()
  local hints = require "ticker.ui.hints"
  local right = { hints.button(help_action) }
  if not hints.shown() then
    return { {}, spread({ { store.provider.label, hl(P.faint) } }, right, B.w) }
  end

  local list = vim.tbl_filter(hints.applies, HINTS)
  local left = hints.fit(list, B.w - draw.width(right) - 2, function(shown)
    local out = {}
    for i, h in ipairs(shown) do
      if i > 1 then
        out[#out + 1] = { "   ", hl(nil) }
      end
      vim.list_extend(out, hints.chunks(h, hint_actions[h.label]))
    end
    return out
  end)
  return { {}, spread(left, right, B.w) }
end

function M.hints_changed()
  if valid() then
    volt.redraw(B.buf, "footer")
  end
end

---------------------------------------------------------------- layout

-- stylua: ignore
M.layout = {
  { name = "header", lines = M.header },
  { name = "quote",  lines = M.quote },
  { name = "chart",  lines = M.chart },
  { name = "slider", lines = M.slider },
  { name = "stats",  lines = M.stats },
  { name = "title",  lines = M.title },
  { name = "grid",   lines = M.grid },
  { name = "footer", lines = M.footer },
}

-- stocks without a key: the connect card stands in for the quote, chart, slider and stats
-- stylua: ignore
M.locked_layout = {
  { name = "header",  lines = M.header },
  { name = "connect", lines = M.connect },
  { name = "title",   lines = M.title },
  { name = "grid",    lines = M.grid },
  { name = "footer",  lines = M.footer },
}

---------------------------------------------------------------- window

-- Work out the board's size from the editor's. Volt fixes section heights when the board opens.
local function measure()
  B.xpad, B.gap = 2, 2
  local maxw = math.min(cfg.options.board.max_width, vim.o.columns - 4) - 2 * B.xpad - 2 -- 2 for the invisible border
  B.card_w = math.floor((maxw - 3 * B.gap) / 4)
  B.w = 4 * B.card_w + 3 * B.gap
  B.cw = B.w - 12 -- room for the price labels on the right

  local card_rows = math.ceil(#store.list / 4)
  B.price_rows = price.rows()
  local function fixed(compact)
    local card_h = compact and 3 or 5
    -- header 2, quote (price, change, blank), chart axis + gap 2, slider 3, stats 3, title 2, footer 2, cards
    return 14 + B.price_rows + 2 + card_rows * card_h + (card_rows - 1)
  end

  -- the chart comes first: cards lose their top and bottom margins before the chart drops below 12 rows
  local avail = vim.o.lines - 4 -- border, statusline and command line
  B.compact = avail - fixed(false) < 12
  B.H = math.min(14, avail - fixed(B.compact))

  if B.card_w < 16 or B.H < 4 then
    return false,
      ("Ticker needs a window of at least 80×%d (this one is %d×%d)"):format(
        fixed(true) + 8,
        vim.o.columns,
        vim.o.lines
      )
  end
  return true
end

local function clear_hover()
  vim.g.nvmark_hovered = nil
  local st = require("volt.state")[B.buf]
  if st then
    st.hovered_extmarks = nil
  end
end

-- no terminal cursor in the board: it would sit in the first cell as a stray mark
local function hide_cursor()
  cursor.hide "board"
end

local function show_cursor()
  cursor.show "board"
end

local function cleanup()
  show_cursor()
  if not B.reopen then
    require("ticker.alerts").seen(S.sym)
  end
  store.unsubscribe "board"
  chart.release "board"
  vim.on_key(nil, B.key_ns)
  if B.dim_win and api.nvim_win_is_valid(B.dim_win) then
    api.nvim_win_close(B.dim_win, true)
  end
  if B.origin_win and api.nvim_win_is_valid(B.origin_win) then
    api.nvim_set_current_win(B.origin_win)
  end
  B.buf, B.win, B.dim_buf, B.dim_win = nil, nil, nil, nil
  clear_hover()
  if B.reopen then
    B.reopen = nil
    vim.schedule(M.open)
  end
end

function M.close()
  if B.win and api.nvim_win_is_valid(B.win) then
    api.nvim_win_close(B.win, true) -- Volt's WinClosed handler cleans up the rest
  end
end

-- Close and open again: the watchlist's length changed, or the editor was resized.
function M.rebuild()
  if valid() then
    B.reopen = true
    M.close()
  end
end

-- The dimming over the editor: black with a trace of the theme's background. The trace matters: Neovim keeps
-- blended colours cached across theme changes, keyed by the highlights involved, so a dim colour that never
-- changed would keep blending in the old theme's background, leaving dark blocks behind the board.
local function dim_hl()
  local bg = api.nvim_get_hl(0, { name = "Normal", link = false }).bg
  local tint = draw.mix("#000000", bg and ("#%06x"):format(bg) or draw.palette().bg, 10)
  local ns = api.nvim_create_namespace "ticker_dim"
  api.nvim_set_hl(ns, "Normal", { bg = tint })
  api.nvim_set_hl(ns, "EndOfBuffer", { fg = tint })
  return ns
end

function M.restyle()
  if valid() then
    cursor.restyle()
    dim_hl()
    draw.window_hl(B.ns)
    M.redraw()
  end
end

local function set_keys()
  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = B.buf, nowait = true })
  end

  local function move(step)
    return function()
      clear_hover()
      local v = view()
      if v then
        B.cursor = math.max(1, math.min(v.n, (B.cursor or v.n) + step))
        volt.redraw(B.buf, { "quote", "chart" })
      end
    end
  end

  local function jump(to_end)
    return function()
      clear_hover()
      local v = view()
      if v then
        B.cursor = to_end and v.n or 1
        volt.redraw(B.buf, { "quote", "chart" })
      end
    end
  end

  for k = 1, #store.periods do
    map(tostring(k), function()
      ui.set_period(k)
    end)
  end
  map("H", function()
    ui.set_period(S.period - 1)
  end)
  map("L", function()
    ui.set_period(S.period + 1)
  end)

  map("h", move(-1))
  map("l", move(1))
  map("<Left>", move(-1))
  map("<Right>", move(1))
  map("0", jump(false))
  map("$", jump(true))

  map("<Tab>", function()
    ui.cycle(1)
  end)
  map("<S-Tab>", function()
    ui.cycle(-1)
  end)
  map("]", function()
    ui.cycle(1)
  end)
  map("[", function()
    ui.cycle(-1)
  end)
  map("<C-t>", "<Nop>")

  map("s", function()
    require("ticker.sidebar").toggle()
  end)
  map("c", function()
    require("ticker").connect()
  end)
  map("o", function()
    if store.mode == "locked" then
      store.open_signup()
    end
  end)
  map("a", set_alert)
  map("A", alerts.list)
  map("m", store.toggle_market)
  map("R", store.refresh_now)
  map("?", function()
    require("ticker.ui.hints").toggle()
  end)

  map("<Esc>", function()
    if B.cursor then
      B.cursor = nil
      volt.redraw(B.buf, { "quote", "chart" })
    else
      M.close()
    end
  end)
end

local function on_data(what)
  if not valid() then
    return
  end
  if what.reset then
    ui.ensure_selection()
    return M.rebuild()
  end
  M.redraw(what)
end

function M.open()
  if valid() then
    return api.nvim_set_current_win(B.win)
  end

  store.init()
  ui.ensure_selection()
  local fits, msg = measure()
  if not fits then
    return vim.notify(msg, vim.log.levels.WARN)
  end

  draw.set_palette()
  ui.watch_theme()
  B.cursor, B.hover_col = nil, nil
  B.origin_win = api.nvim_get_current_win()
  B.ns = api.nvim_create_namespace "ticker_board"
  B.key_ns = api.nvim_create_namespace "ticker_board_keys"
  -- No bufhidden=wipe on the board's buffers: Volt deletes them when the board closes, and its newer versions
  -- close the window first, which would already have wiped them ("Invalid buffer id", and no reopen on rebuild).
  B.buf = api.nvim_create_buf(false, true)

  local layout = store.mode == "locked" and M.locked_layout or M.layout
  volt.gen_data { { buf = B.buf, layout = layout, xpad = B.xpad, ns = B.ns } }
  local h = require("volt.state")[B.buf].h
  local w = B.w + 2 * B.xpad

  -- dim the editor behind the board
  B.dim_buf = api.nvim_create_buf(false, true)
  B.dim_win = api.nvim_open_win(B.dim_buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = vim.o.columns,
    height = vim.o.lines,
    style = "minimal",
    focusable = false,
    zindex = 40,
  })
  api.nvim_win_set_hl_ns(B.dim_win, dim_hl())
  vim.wo[B.dim_win].winblend = 35

  B.win = api.nvim_open_win(B.buf, true, {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - h - 2) / 2) - 1),
    col = math.floor((vim.o.columns - w - 2) / 2),
    width = w,
    height = h,
    style = "minimal",
    border = "single",
    zindex = 50,
  })
  draw.window_hl(B.ns)
  api.nvim_win_set_hl_ns(B.win, B.ns)

  volt.run(B.buf, { h = h, w = w })
  require("volt.events").add(B.buf)
  volt.mappings { bufs = { B.buf, B.dim_buf }, winclosed_event = true, after_close = cleanup }
  set_keys()
  hide_cursor()
  api.nvim_create_autocmd("BufEnter", { buffer = B.buf, callback = hide_cursor })
  api.nvim_create_autocmd("BufLeave", { buffer = B.buf, callback = show_cursor })

  -- leaving the board with the mouse clears its hover state
  local mouse_move = vim.keycode "<MouseMove>"
  vim.on_key(function(key)
    if key == mouse_move and type(vim.g.nvmark_hovered) == "string" and valid() then
      if vim.fn.getmousepos().winid ~= B.win then
        local hovered = vim.g.nvmark_hovered
        if
          hovered == "chart"
          or hovered == "help"
          or hovered:match "^period"
          or hovered:match "^card_"
          or hovered:match "^connect_"
          or hovered:match "^hint_"
        then
          vim.schedule(function()
            clear_hover()
            M.redraw()
          end)
        end
      end
    end
  end, B.key_ns)

  store.subscribe("board", on_data)
  store.want(S.sym, S.period)
end

function M.toggle()
  if valid() then
    M.close()
  else
    M.open()
  end
end

return M
