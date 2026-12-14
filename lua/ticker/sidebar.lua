-- The sidebar: a split beside your code with the watchlist as rows and the selected symbol's chart below.
-- It never takes focus on its own: opening it keeps you where you were. A click or <C-w>l focuses it, like any
-- window, so its keys work; Esc goes back to your code.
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
local SB = S.side
local hl, push, spread, strw = draw.hl, draw.push, draw.spread, draw.strw
local PAD = { " " } -- one column of margin on each side; the hl is filled in per draw

local function valid()
  return SB.buf and api.nvim_buf_is_valid(SB.buf) and SB.win and api.nvim_win_is_valid(SB.win)
end
M.is_open = valid

function M.redraw(what)
  if not valid() then
    return
  end
  what = what or {}
  if what.flash then
    volt.redraw(SB.buf, { "list", "detail" })
  else
    volt.redraw(SB.buf, "all")
  end
end

-- Redraw only these sections (the spinner's frames).
function M.redraw_sections(names)
  if valid() then
    volt.redraw(SB.buf, names)
  end
end

local function pad()
  return { PAD[1], hl(nil) }
end

local function view()
  return store.view(S.sym, S.period, SB.cw)
end

local function cross(v)
  local col = vim.g.nvmark_hovered == "sbchart" and SB.hover_col or SB.cursor
  if col and v then
    return math.max(1, math.min(v.n, col))
  end
end

---------------------------------------------------------------- head

local tab_actions = {}
local function tab_action(market)
  tab_actions[market] = tab_actions[market]
    or {
      click = function()
        store.set_market(market)
      end,
      hover = { id = "sbtab_" .. market, redraw = "head" },
    }
  return tab_actions[market]
end

function M.head()
  local right = draw.status(store, true, { "ticker.sidebar", "head" })
  right[#right + 1] = pad()
  local left = { pad() }
  local tabs, at, w = ui.market_tabs(tab_action, "Watchlist")
  if store.mode ~= "sim" and draw.width(left) + draw.width(tabs) + 1 + draw.width(right) > SB.W then
    -- too narrow for both tabs: the one shown, which switches when clicked
    local shown = store.shown_market()
    local P, other = draw.palette(), shown == "stocks" and "crypto" or "stocks"
    local label = (require("ticker.ui.hints").icon(shown) or "") .. (shown == "stocks" and "Stocks" or "Crypto")
    tabs, at, w = { { label, hl(P.text, nil, true), tab_action(other) } }, 0, draw.strw(label)
  end
  vim.list_extend(left, tabs)
  local rule = { pad() }
  vim.list_extend(rule, ui.tab_rule(at, w, SB.cw))
  return { spread(left, right, SB.W), rule }
end

---------------------------------------------------------------- rows

local row_actions = {}
local function row_action(sym)
  row_actions[sym] = row_actions[sym]
    or {
      click = function()
        ui.select(sym)
      end,
      hover = { id = "sbrow_" .. sym, redraw = "list" },
    }
  return row_actions[sym]
end

-- One watchlist row. While stocks wait for a key, the rows are a quiet preview: your symbols, no prices.
local function row(sym, widths)
  local P = draw.palette()
  local locked = store.mode == "locked"
  local info, q = store.info[sym], store.quotes[sym]
  local sel = not locked and sym == S.sym
  local act = not locked and row_action(sym) or nil
  local bg = sel and (SB.focused and P.selected_focus or P.selected)
    or act and vim.g.nvmark_hovered == "sbrow_" .. sym and P.card_hover
    or P.bg
  local d, pct = store.day_change(sym)
  local c = d and (d >= 0 and P.up or P.down) or P.faint
  local price = q and fmt.price(q.price) or "—"
  local change = pct and ((d >= 0 and "▲ " or "▼ ") .. ("%.2f%%"):format(math.abs(pct))) or ""
  local flash = store.flash[sym]
  local price_fg = flash == "up" and P.up or flash == "down" and P.down or (q and P.text or P.faint)

  local line = {}
  push(line, sel and "▎" or " ", hl(P.accent, bg), act)
  push(line, info.label, hl(sel and P.accent or locked and P.dim or P.text, bg, true), act)
  local bell, bell_fg = alerts.bell(sym)
  bell = bell and " " .. bell or "" -- its trailing space is the gap to what follows
  push(line, bell, hl(bell_fg, bg), act)
  -- right side: [sparkline]  price  change
  local right_w = (widths.spark > 0 and widths.spark + 2 or 0) + widths.price + 2 + 8
  local gap = SB.W - 2 - strw(info.label) - strw(bell) - right_w
  push(line, string.rep(" ", math.max(bell == "" and 1 or 0, gap)), hl(nil, bg), act)
  if widths.spark > 0 then
    -- the day's chart: in pixels where the terminal can, else a text sparkline
    local cells, fg = chart.mini("side", sym, widths.spark, 1, false)
    if cells then
      push(line, cells[1], hl(fg, bg), act)
    else
      local series = store.day_series(sym)
      push(
        line,
        series and draw.spark(series, widths.spark) or string.rep(" ", widths.spark),
        hl(draw.mix(c, bg, 30), bg),
        act
      )
    end
    push(line, "  ", hl(nil, bg), act)
  end
  push(line, string.rep(" ", widths.price - strw(price)), hl(nil, bg), act)
  push(line, price, hl(price_fg, bg), act)
  push(line, string.rep(" ", 2 + 8 - strw(change)), hl(nil, bg), act)
  push(line, change, hl(c, bg), act)
  push(line, " ", hl(nil, bg), act)
  return line
end

function M.list()
  local price_w, name_w, bell_w = 1, 1, 1
  for _, sym in ipairs(store.list) do
    local q = store.quotes[sym]
    price_w = math.max(price_w, strw(q and fmt.price(q.price) or "—"))
    local label, bell = strw(store.info[sym].label), alerts.bell(sym)
    name_w = math.max(name_w, label)
    bell_w = math.max(bell_w, label + (bell and strw(bell) or 0))
  end
  -- a sparkline when the sidebar is wide enough for one of at least 6 columns
  local room = SB.W - 2 - name_w - (price_w + 10) - 3
  -- a bell after the longest name takes its room from the sparkline, which may then shrink to 4 columns
  local spark = math.min(8, math.max(4, room - (bell_w - name_w)))
  local widths = { price = price_w, spark = room >= 6 and spark or 0 }
  local lines = {}
  for _, sym in ipairs(store.list) do
    lines[#lines + 1] = row(sym, widths)
  end
  return lines
end

---------------------------------------------------------------- detail

function M.detail()
  local P = draw.palette()
  local info = store.info[S.sym]
  local q = store.quotes[S.sym]
  local v = view()
  local col = cross(v)
  local val = v and (col and v.vals[col] or v.vals[v.n]) or (q and q.price)

  -- the name, symbol and alerts, like the board; the symbol goes when a long name needs the room
  local name_line = vim.list_extend({ pad() }, draw.name_line(info, SB.cw, hl(P.text, nil, true), hl(P.dim)))
  local note = alerts.note(S.sym, SB.W - 1 - draw.width(name_line) - 2)
  if #note > 0 then
    name_line[#name_line + 1] = { "  ", hl(nil) }
    vim.list_extend(name_line, note)
  end
  local lines = {
    {},
    { pad(), { string.rep("─", SB.cw), hl(P.rule) } },
    {},
    name_line,
  }

  -- the price: an image or block digits where they fit, else bold text; it flashes when it ticks
  local flash = not col and store.flash[S.sym]
  local color = col and P.accent or flash == "up" and P.up or flash == "down" and P.down or (val and P.text or P.faint)
  for _, line in ipairs(price.lines { owner = "side", val = val, color = color, width = SB.cw, rows = SB.price_rows }) do
    table.insert(line, 1, pad())
    lines[#lines + 1] = line
  end

  local change = { pad() }
  if v and val then
    vim.list_extend(change, ui.change_line(v, col, SB.cw))
  end
  lines[#lines + 1] = change
  return lines
end

---------------------------------------------------------------- chart

local chart_action = {
  hover = {
    id = "sbchart",
    redraw = { "detail", "chart" },
    callback = function()
      SB.hover_col = math.max(1, math.min(SB.cw, vim.fn.getmousepos().column - 1))
    end,
  },
  click = function()
    SB.cursor = SB.hover_col
  end,
}

function M.chart()
  local P = draw.palette()
  local v = view()
  local message, spinner
  if not (v and v.n > 0) then
    message, spinner = store.empty_chart(S.sym, S.period, "ticker.sidebar")
  end
  local lines = chart.lines("side", {
    v = v,
    H = SB.H,
    cw = SB.cw,
    col = cross(v),
    action = chart_action,
    message = message,
    spinner = spinner,
    alerts = alerts.prices(S.sym),
  })
  for _, line in ipairs(lines) do
    table.insert(line, 1, pad())
  end

  -- the first and last times under the chart
  local axis = { pad() }
  if v then
    local per = store.periods[S.period]
    local a, b
    if v.session then
      a, b = store.time_label(v.session[1], "hm"), store.time_label(v.session[2], "hm")
    else
      local kind = per.key == "1D" and "hm" or per.axis == "wd" and "wd_md" or per.point
      a, b = store.time_label(v.times[1], kind), store.time_label(v.times[v.n], kind)
    end
    axis = spread({ pad(), { a, hl(P.faint) } }, { { b, hl(P.faint) }, pad() }, SB.W)
  end
  lines[#lines + 1] = axis
  lines[#lines + 1] = {}
  return lines
end

---------------------------------------------------------------- periods

local period_actions = {}
for k = 1, #store.periods do
  period_actions[k] = {
    click = function()
      ui.set_period(k)
    end,
    hover = { id = "sbperiod" .. k, redraw = "periods" },
  }
end

function M.periods()
  local P = draw.palette()
  local n = #store.periods
  local slot = math.floor(SB.cw / n)
  local line = { pad() }
  for k = 1, n do
    local key = store.periods[k].key
    local active = k == S.period
    local label = active and (" " .. key .. " ") or key
    local w = strw(label)
    local left = math.floor((slot - w) / 2)
    local group = active and hl(P.accent, draw.tint(P.accent, 0.16), true)
      or hl(vim.g.nvmark_hovered == "sbperiod" .. k and P.text or P.dim)
    push(line, string.rep(" ", left), hl(nil), period_actions[k])
    push(line, label, group, period_actions[k])
    push(line, string.rep(" ", slot - w - left), hl(nil), period_actions[k])
  end
  return { line }
end

---------------------------------------------------------------- connect

local connect_actions = {}
for _, b in ipairs(ui.connect_card.buttons) do
  connect_actions[b.id] = {
    click = ui.connect_runs[b.id],
    hover = { id = "sbconnect_" .. b.id, redraw = "connect" },
  }
end

-- In place of the selected symbol's price and chart while stocks wait for a key: what's needed, wrapped to the
-- sidebar, then the three buttons as full-width rows with their keys on the right.
function M.connect()
  local P = draw.palette()
  local card = ui.connect_card
  local lines = { {}, { pad(), { string.rep("─", SB.cw), hl(P.rule) } }, {} }
  for _, text in ipairs(ui.wrap(card.title, SB.cw)) do
    lines[#lines + 1] = { pad(), { text, hl(P.text, nil, true) } }
  end
  for _, text in ipairs(ui.wrap(card.note, SB.cw)) do
    lines[#lines + 1] = { pad(), { text, hl(P.dim) } }
  end
  for _, b in ipairs(card.buttons) do
    local act = connect_actions[b.id]
    local bg = vim.g.nvmark_hovered == act.hover.id and P.card_hover or P.card
    local icon, label = ui.button_label(b)
    local left = { { " ", hl(nil, bg), act } }
    if icon then
      left[#left + 1] = { icon, hl(P.accent, bg), act }
    end
    left[#left + 1] = { label, hl(P.text, bg, true), act }
    local right = { { b.key .. " ", hl(P.dim, bg), act } }
    local gap = math.max(1, SB.cw - draw.width(left) - draw.width(right))
    lines[#lines + 1] = {}
    local line = { pad() }
    vim.list_extend(line, left)
    line[#line + 1] = { string.rep(" ", gap), hl(nil, bg), act }
    vim.list_extend(line, right)
    lines[#lines + 1] = line
  end
  return lines
end

---------------------------------------------------------------- foot

local function toggle_inspect()
  local v = view()
  if v then
    SB.cursor = not SB.cursor and v.n or nil
    volt.redraw(SB.buf, { "detail", "chart" })
  end
end

local function later(fn)
  return function()
    vim.schedule(fn)
  end
end

local function set_alert()
  local v = view()
  ui.set_alert(v, cross(v))
end

-- the hints, two to a line
local back -- defined below, with the other window helpers
-- stylua: ignore
local HINTS = {
  { icon = "symbol",  key = "j k", label = "symbol",  run = function() ui.cycle(1) end, data = true },
  { icon = "period",  key = "1-6", label = "period",  run = function() ui.set_period(S.period % #store.periods + 1) end, data = true },
  { icon = "inspect", key = "h l", label = "inspect", run = toggle_inspect, data = true },
  { icon = "alert",   key = "a",   label = "alert",   run = later(set_alert), data = true },
  { icon = "list",    key = "A",   label = "alert list", run = later(alerts.list), data = true },
  { icon = "board",   key = "⏎",   label = "board",   run = later(function() require("ticker.board").open() end) },
  { icon = "market",  key = "m",   label = "market",  run = function() store.toggle_market() end, live = true },
  { icon = "connect", key = "c",   label = "connect", run = later(function() require("ticker").connect() end), keyless = true },
  { icon = "refresh", key = "R",   label = "refresh", run = function() store.refresh_now() end, data = true },
  { icon = "close",   key = "q",   label = "close",   run = later(function() M.close() end) },
  { icon = "back",    key = "Esc", label = "back",    run = later(function() back() end) },
}
local hint_actions = {}
for _, h in ipairs(HINTS) do
  if h.run then
    hint_actions[h.label] = { click = h.run, hover = { id = "sbhint_" .. h.label, redraw = "foot" } }
  end
end
local help_action = {
  click = function()
    require("ticker.ui.hints").toggle()
  end,
  hover = { id = "sbhelp", redraw = "foot" },
}

local function shown_hints()
  return vim.tbl_filter(require("ticker.ui.hints").applies, HINTS)
end

-- The data source and a help button; with the hints shown, they sit above in two columns.
function M.foot()
  local P = draw.palette()
  local hints = require "ticker.ui.hints"
  local lines = { {} }
  if hints.shown() then
    local list, colw = shown_hints(), math.floor(SB.cw / 2)
    for i = 1, #list, 2 do
      local line = { pad() }
      for j = i, math.min(i + 1, #list) do
        local chunks = hints.chunks(list[j], hint_actions[list[j].label])
        vim.list_extend(line, chunks)
        if j == i then
          push(line, string.rep(" ", math.max(1, colw - draw.width(chunks))), hl(nil))
        end
      end
      lines[#lines + 1] = line
    end
    lines[#lines + 1] = {}
  end
  local left = { pad(), { store.provider.label, hl(P.faint) } }
  lines[#lines + 1] = spread(left, { hints.button(help_action), pad() }, SB.W)
  return lines
end

-- lines the foot takes: blank, hints (two to a line) and a blank after them when shown, source line
local function foot_height()
  if not require("ticker.ui.hints").shown() then
    return 2
  end
  return 3 + math.ceil(#shown_hints() / 2)
end

---------------------------------------------------------------- building

local function measure()
  SB.W = api.nvim_win_get_width(SB.win)
  SB.cw = SB.W - 2
  SB.price_rows = price.rows()
  -- head, rows, detail (rule, name, price, change), axis + gap, periods, foot
  local fixed = 2 + #store.list + 5 + SB.price_rows + 2 + 1 + foot_height()
  local H = math.min(14, api.nvim_win_get_height(SB.win) - fixed)
  SB.H = H >= 3 and H or 0
end

local function layout()
  if store.mode == "locked" then
    return {
      { name = "head", lines = M.head },
      { name = "list", lines = M.list },
      { name = "connect", lines = M.connect },
      { name = "foot", lines = M.foot },
    }
  end
  local L = {
    { name = "head", lines = M.head },
    { name = "list", lines = M.list },
    { name = "detail", lines = M.detail },
  }
  if SB.H > 0 then
    L[#L + 1] = { name = "chart", lines = M.chart }
  end
  L[#L + 1] = { name = "periods", lines = M.periods }
  L[#L + 1] = { name = "foot", lines = M.foot }
  return L
end

local function build()
  measure()
  vim.bo[SB.buf].modifiable = true
  api.nvim_buf_clear_namespace(SB.buf, SB.ns, 0, -1)
  volt.gen_data { { buf = SB.buf, layout = layout(), xpad = 0, ns = SB.ns } }
  volt.run(SB.buf, { h = require("volt.state")[SB.buf].h, w = SB.W })
  SB.size = SB.W .. "x" .. api.nvim_win_get_height(SB.win)
end

-- the foot's height changes with the hints, and Volt fixes heights at build time
function M.hints_changed()
  vim.schedule(function()
    if valid() then
      build()
    end
  end)
end

local function clear_hover()
  vim.g.nvmark_hovered = nil
  local st = SB.buf and require("volt.state")[SB.buf]
  if st then
    st.hovered_extmarks = nil
  end
end

-- While the sidebar has focus, the terminal cursor is hidden (nothing in the sidebar uses it, so it would sit
-- in the top-left corner as a stray mark) and the selected row brightens to show where you are instead.
local function set_focus(on)
  if on then
    cursor.hide "sidebar"
  else
    cursor.show "sidebar"
  end
  if SB.focused ~= on then
    SB.focused = on
    if valid() then
      volt.redraw(SB.buf, { "list" })
    end
  end
end

local function code_win(win)
  return win and win ~= SB.win and api.nvim_win_is_valid(win) and api.nvim_win_get_config(win).relative == ""
end

-- The tab's windows that aren't floating: popups (notifications, a key screencaster) don't count as a
-- window the editor can be left with.
local function layout_wins(tab)
  return vim.tbl_filter(function(win)
    return api.nvim_win_get_config(win).relative == ""
  end, api.nvim_tabpage_list_wins(tab))
end

-- The code window you came from, kept across a trip to the board: once the board closes, Neovim's previous
-- window is the sidebar itself, so `wincmd p` would go nowhere.
local function note_origin()
  local prev = vim.fn.win_getid(vim.fn.winnr "#")
  if code_win(prev) then
    SB.from = prev
  end
end

-- back to your code: the window you came from, or else another code window in this tab
function back()
  if code_win(SB.from) and api.nvim_win_get_tabpage(SB.from) == api.nvim_get_current_tabpage() then
    return api.nvim_set_current_win(SB.from)
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if code_win(win) then
      return api.nvim_set_current_win(win)
    end
  end
end

local function cleanup()
  cursor.show "sidebar"
  require("ticker.alerts").seen(S.sym)
  SB.focused, SB.from = nil, nil
  store.unsubscribe "sidebar"
  chart.release "side"
  if SB.key_ns then
    vim.on_key(nil, SB.key_ns)
  end
  pcall(api.nvim_del_augroup_by_name, "TickerSidebar")
  local hovered = vim.g.nvmark_hovered
  if type(hovered) == "string" and hovered:sub(1, 2) == "sb" then
    vim.g.nvmark_hovered = nil
  end
  SB.buf, SB.win, SB.cursor, SB.hover_col = nil, nil, nil, nil
end

local function window_options(win)
  local wo = vim.wo[win]
  wo.winfixwidth = true
  wo.winfixbuf = true
  wo.wrap = false
  wo.number = false
  wo.relativenumber = false
  wo.cursorline = false
  wo.cursorcolumn = false
  wo.signcolumn = "no"
  wo.foldcolumn = "0"
  wo.statuscolumn = ""
  wo.list = false
  wo.spell = false
  wo.colorcolumn = ""
  wo.fillchars = "eob: "
  wo.scrolloff = 0
  wo.sidescrolloff = 0
  wo.winbar = ""
end

function M.restyle()
  if valid() then
    cursor.restyle()
    draw.window_hl(SB.ns)
    M.redraw()
  end
end

local function set_keys()
  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = SB.buf, nowait = true })
  end
  local function cycle(step)
    return function()
      ui.cycle(step)
    end
  end
  local function move(step)
    return function()
      clear_hover()
      local v = view()
      if v then
        SB.cursor = math.max(1, math.min(v.n, (SB.cursor or v.n) + step))
        volt.redraw(SB.buf, { "detail", "chart" })
      end
    end
  end

  map("j", cycle(1))
  map("k", cycle(-1))
  map("<Down>", cycle(1))
  map("<Up>", cycle(-1))
  map("<Tab>", cycle(1))
  map("<S-Tab>", cycle(-1))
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
  map("<CR>", function()
    require("ticker.board").open()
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
  map("q", M.close)
  map("?", function()
    require("ticker.ui.hints").toggle()
  end)
  map("<Esc>", function()
    if SB.cursor then
      SB.cursor = nil
      volt.redraw(SB.buf, { "detail", "chart" })
    else
      back()
    end
  end)
end

local function autocmds()
  local group = api.nvim_create_augroup("TickerSidebar", {})
  api.nvim_create_autocmd("BufEnter", {
    group = group,
    buffer = SB.buf,
    callback = function()
      note_origin()
      set_focus(true)
    end,
  })
  api.nvim_create_autocmd("BufLeave", {
    group = group,
    buffer = SB.buf,
    callback = function()
      set_focus(false)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(SB.win),
    once = true,
    callback = function()
      vim.schedule(cleanup)
    end,
  })
  -- rebuild when the window changes size: Volt fixes section heights at build time
  api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = function()
      vim.schedule(function()
        if valid() and SB.size ~= api.nvim_win_get_width(SB.win) .. "x" .. api.nvim_win_get_height(SB.win) then
          build()
        end
      end)
    end,
  })
  -- don't leave the sidebar behind as the only window when you quit the last code window of its tab
  api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      if
        not valid()
        or api.nvim_get_current_win() == SB.win
        or api.nvim_win_get_tabpage(SB.win) ~= api.nvim_get_current_tabpage()
      then
        return
      end
      if #layout_wins(0) <= 2 then -- the sidebar and the window you're quitting
        pcall(api.nvim_win_close, SB.win, true)
      end
    end,
  })
end

local function on_data(what)
  if not valid() then
    return
  end
  if what.reset then
    ui.ensure_selection()
    return build()
  end
  M.redraw(what)
end

function M.open()
  if valid() then
    return
  end
  store.init()
  ui.ensure_selection()
  draw.set_palette()
  ui.watch_theme()

  local o = cfg.options.sidebar
  SB.ns = api.nvim_create_namespace "ticker_sidebar"
  SB.key_ns = api.nvim_create_namespace "ticker_sidebar_keys"
  SB.buf = api.nvim_create_buf(false, true)
  vim.bo[SB.buf].bufhidden = "wipe"
  pcall(api.nvim_buf_set_name, SB.buf, "Ticker")
  SB.win = api.nvim_open_win(SB.buf, false, {
    split = o.side == "left" and "left" or "right",
    win = -1,
    width = o.width,
  })
  window_options(SB.win)
  draw.window_hl(SB.ns)
  api.nvim_win_set_hl_ns(SB.win, SB.ns)

  build()
  require("volt.events").add(SB.buf)
  set_keys()
  autocmds()

  -- moving the mouse out of the sidebar clears its hover state
  local mouse_move = vim.keycode "<MouseMove>"
  vim.on_key(function(key)
    if key ~= mouse_move or not valid() then
      return
    end
    local hovered = vim.g.nvmark_hovered
    if type(hovered) == "string" and hovered:sub(1, 2) == "sb" and vim.fn.getmousepos().winid ~= SB.win then
      vim.schedule(function()
        clear_hover()
        M.redraw()
      end)
    end
  end, SB.key_ns)

  store.subscribe("sidebar", on_data)
  store.want(S.sym, S.period)
end

function M.close()
  if valid() then
    if #layout_wins(api.nvim_win_get_tabpage(SB.win)) == 1 then
      -- never close the last window: give the editor an empty one first
      api.nvim_open_win(api.nvim_create_buf(true, false), true, { split = "left", win = SB.win })
    end
    api.nvim_win_close(SB.win, true)
  end
end

function M.toggle()
  if valid() then
    M.close()
  else
    M.open()
  end
end

return M
