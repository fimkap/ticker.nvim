-- Actions shared by the board and the sidebar: selecting a symbol or a period, and redrawing whatever is open.
local S = require "ticker.state"
local store = require "ticker.store"

local M = {}

function M.redraw(what)
  if package.loaded["ticker.board"] then
    require("ticker.board").redraw(what)
  end
  if package.loaded["ticker.sidebar"] then
    require("ticker.sidebar").redraw(what)
  end
end

function M.ensure_selection()
  if not (S.sym and store.info[S.sym]) then
    S.sym = store.list[1]
  end
  S.period = math.max(1, math.min(#store.periods, S.period or 1))
  store.want(S.sym, S.period)
end

-- The market tabs, "󰄪 Stocks   󰠓 Crypto": the one shown bright with an accent icon, each a button made by
-- `action(market)`. Without a key, Stocks carries a lock (picking it shows how to connect). Returns the chunks,
-- then the first column and width of the one shown, for the bar under it. Simulated prices have one list, so they
-- get the plain title `plain` and no bar.
function M.market_tabs(action, plain)
  local draw, hints = require "ticker.ui.draw", require "ticker.ui.hints"
  local P, hl = draw.palette(), draw.hl
  if store.mode == "sim" then
    return { { plain, hl(P.dim, nil, true) } }, 0, 0
  end
  local out, col, at, w = {}, 0, 0, 0
  for i, market in ipairs { "stocks", "crypto" } do
    if i > 1 then
      out[#out + 1] = { "   ", hl(nil) }
      col = col + 3
    end
    local act = action(market)
    local on = store.shown_market() == market
    local lit = on or vim.g.nvmark_hovered == act.hover.id
    local start = col
    local icon = hints.icon(market)
    if icon then
      out[#out + 1] = { icon, hl(on and P.accent or lit and P.text or P.dim), act }
      col = col + draw.strw(icon)
    end
    local label = market == "stocks" and "Stocks" or "Crypto"
    out[#out + 1] = { label, hl(lit and P.text or P.dim, nil, on), act }
    col = col + draw.strw(label)
    local lock = market == "stocks" and hints.icon "lock"
    if lock and not require("ticker.keys").alpaca() then
      lock = vim.trim(lock) -- no space after it: the accent bar ends under the lock when Stocks is shown
      out[#out + 1] = { " " .. lock, hl(lit and P.text or P.faint), act }
      col = col + 1 + draw.strw(lock)
    end
    if on then
      at, w = start, col - start
    end
  end
  return out, at, w
end

-- What the views show in place of prices when you pick Stocks without a key (store mode "locked"): what's
-- needed, then three buttons. Each view lays them out and makes the buttons; nothing asks for the key until
-- you press "Enter my key".
-- stylua: ignore
M.connect_card = {
  title = "Live stock prices need a free Alpaca key",
  note  = "Free at app.alpaca.markets. Your key stays on this machine.",
  buttons = {
    { id = "signup",  icon = "signup",  label = "Get a free key", key = "o", arrow = true },
    { id = "connect", icon = "connect", label = "Enter my key",   key = "c" },
    { id = "crypto",  icon = "crypto",  label = "Back to crypto", key = "m" },
  },
}

-- what each button does; the key prompt waits for the click or key that asked, so it has the command line
M.connect_runs = {
  signup = function()
    store.open_signup()
  end,
  connect = function()
    vim.schedule(function()
      require("ticker").connect()
    end)
  end,
  crypto = function()
    store.set_market "crypto"
  end,
}

-- A button's label: its icon, or an arrow after "Get a free key" when there are no icons.
function M.button_label(b)
  local icon = require("ticker.ui.hints").icon(b.icon)
  return icon, b.label .. ((not icon and b.arrow) and " ↗" or "")
end

-- Split `text` into lines of at most `width` columns, at spaces.
function M.wrap(text, width)
  local draw = require "ticker.ui.draw"
  local lines, line = {}, ""
  for word in text:gmatch "%S+" do
    local next_line = line == "" and word or (line .. " " .. word)
    if line ~= "" and draw.strw(next_line) > width then
      lines[#lines + 1] = line
      line = word
    else
      line = next_line
    end
  end
  if line ~= "" then
    lines[#lines + 1] = line
  end
  return lines
end

-- The line under the tabs: a rule `width` columns wide with an accent bar under columns at+1 … at+w.
function M.tab_rule(at, w, width)
  local draw = require "ticker.ui.draw"
  local P, hl = draw.palette(), draw.hl
  local out = {}
  for _, part in ipairs { { "─", at, P.rule }, { "━", w, P.accent }, { "─", width - at - w, P.rule } } do
    if part[2] > 0 then
      out[#out + 1] = { string.rep(part[1], part[2]), hl(part[3]) }
    end
  end
  return out
end

function M.select(sym)
  if not store.info[sym] then
    return
  end
  require("ticker.alerts").seen(S.sym) -- you have looked at the one you leave; picking it again clears it too
  S.sym = sym
  S.board.cursor, S.side.cursor = nil, nil
  store.want(S.sym, S.period)
  M.redraw()
end

-- Open the board on `sym` of `market` (the one shown when nil), from a popup. An open board stays and switches.
function M.show(sym, market)
  local board = S.board.win
  local open = board and vim.api.nvim_win_is_valid(board)
  if sym and S.sym ~= sym then
    require("ticker.alerts").seen(S.sym)
    S.sym = sym
    S.board.cursor, S.side.cursor = nil, nil
  end
  if market and market ~= "sim" and store.shown_market() ~= market then
    store.set_market(market) -- an open board is built anew for it, and keeps the symbol chosen above
  elseif store.running() and store.info[S.sym] then
    store.want(S.sym, S.period)
    M.redraw()
  end
  if open then
    if vim.api.nvim_win_is_valid(board) then
      vim.api.nvim_set_current_win(board)
    end
  else
    require("ticker").open()
  end
end

function M.set_period(k)
  S.period = math.max(1, math.min(#store.periods, k))
  S.board.cursor, S.side.cursor = nil, nil
  store.want(S.sym, S.period)
  M.redraw()
end

-- How the change line names the period: "today", "past 5 days", …; `short` for narrow views: "24h", "5 days", …
-- stylua: ignore
local SHORT = { ["5D"] = "5 days", ["1M"] = "1 month", ["6M"] = "6 months", ["1Y"] = "1 year", ["5Y"] = "5 years" }
function M.period_words(pi, short)
  local per = store.periods[pi]
  if per.key == "1D" then
    if store.provider.kind == "crypto" then
      return short and "24h" or "past 24 hours"
    end
    return "today"
  end
  return short and SHORT[per.key] or per.caption:lower()
end

-- The line under the price: "−180.63 (0.29%) ↓ today", coloured by direction.
-- At the crosshair: the change up to that point, then its time. When `width` is short the period words
-- shorten, then go.
function M.change_line(v, col, width)
  local draw, fmt = require "ticker.ui.draw", require "ticker.format"
  local P, hl = draw.palette(), draw.hl
  local val = col and v.vals[col] or v.vals[v.n]
  local d = val - v.ref
  local c = d >= 0 and P.up or P.down
  local pct = v.ref ~= 0 and math.abs(d / v.ref * 100) or 0
  local head = ("%s (%.2f%%) %s"):format(fmt.change(d, val), pct, d >= 0 and "↑" or "↓")
  local line = { { head, hl(c) } }
  local tails = col and { "  " .. store.point_label(v, col, S.period) }
    or { " " .. M.period_words(S.period), " " .. M.period_words(S.period, true) }
  for _, tail in ipairs(tails) do
    if draw.strw(head) + draw.strw(tail) <= width then
      line[2] = { tail, hl(col and P.dim or c) }
      break
    end
  end
  return line
end

-- Ask for an alert on the selected symbol; with a crosshair at column `col` of view `v`, from the price there.
function M.set_alert(v, col)
  if S.sym then
    require("ticker.ui.alerts").ask(S.sym, v and col and col < v.n and v.vals[col] or nil)
  end
end

function M.cycle(step)
  for i, sym in ipairs(store.list) do
    if sym == S.sym then
      return M.select(store.list[(i - 1 + step) % #store.list + 1])
    end
  end
  M.select(store.list[1])
end

-- Follow theme changes (ColorScheme, and NvChad's theme switcher).
local augroup
function M.watch_theme()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("TickerTheme", {})
  vim.api.nvim_create_autocmd({ "ColorScheme", "User" }, {
    group = augroup,
    pattern = { "*", "NvThemeReload" },
    callback = function(ev)
      if ev.event == "User" and ev.match ~= "NvThemeReload" then
        return
      end
      vim.schedule(function()
        require("ticker.ui.draw").set_palette()
        for _, name in ipairs { "ticker.board", "ticker.sidebar", "ticker.ui.popup" } do
          if package.loaded[name] then
            require(name).restyle()
          end
        end
      end)
    end,
  })
end

return M
