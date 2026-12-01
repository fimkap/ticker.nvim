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
end

function M.select(sym)
  if not store.info[sym] then
    return
  end
  S.sym = sym
  S.board.cursor, S.side.cursor = nil, nil
  store.want(S.sym, S.period)
  M.redraw()
end

function M.set_period(k)
  S.period = math.max(1, math.min(#store.periods, k))
  S.board.cursor, S.side.cursor = nil, nil
  store.want(S.sym, S.period)
  M.redraw()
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
        for _, name in ipairs { "ticker.board", "ticker.sidebar" } do
          if package.loaded[name] then
            require(name).restyle()
          end
        end
      end)
    end,
  })
end

return M
