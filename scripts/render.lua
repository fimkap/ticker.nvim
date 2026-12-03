-- Render Ticker's views to an HTML page, headless. Kitty images are laid over their placeholder cells.
--   nvim --headless --clean -l scripts/render.lua out.html [sim|crypto|locked] [cols] [lines]
-- TICKER_HINTS=1 renders with the key hints shown.
-- "crypto" fetches live crypto prices from Alpaca (no key needed); "locked" shows Stocks picked without a key.
local env = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h") .. "/tests/env.lua")
package.path = env.root .. "/tests/?.lua;" .. package.path

local out, mode = arg[1] or "ticker.html", arg[2] or "sim"
vim.o.columns, vim.o.lines = tonumber(arg[3]) or 140, tonumber(arg[4]) or 50
vim.cmd "enew"
vim.api.nvim_win_set_height(0, vim.o.lines - 2) -- headless windows don't follow 'lines' on their own

local api = vim.api
local png = require "png"
require("ticker").setup {
  provider = mode == "sim" and "sim" or "auto",
  market = "crypto",
  hints = vim.env.TICKER_HINTS == "1",
}

local kitty = require "ticker.kitty"
local images = {}
kitty.transmit = function(id, rgba, w, h, cols, rows)
  images[id] = { rgba = rgba, w = w, h = h, cols = cols, rows = rows }
end
kitty.cell_size = function()
  return 16, 34
end

local store = require "ticker.store"
local S = require "ticker.state"
local draw = require "ticker.ui.draw"
local PLACEHOLDER = kitty.utf8(0x10EEEE)

if mode == "locked" then
  require("ticker.keys").alpaca = function() end -- as if there were no key, whatever this machine has
  store.set_market "stocks"
end

-- placeholders say which cell of their image they show: diacritic -> row or column number
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local DIACRITIC = {}
for i = 0, kitty.MAX_CELLS - 1 do
  local chars = {}
  for ch in kitty.cell(0, i):gmatch(UTF8_CHAR) do
    chars[#chars + 1] = ch
  end
  DIACRITIC[chars[3]] = i
end

-- the image cell (row, column) the first placeholder in `text` shows
local function placeholder_pos(text)
  local chars = {}
  for ch in text:gmatch(UTF8_CHAR) do
    chars[#chars + 1] = ch
    if #chars == 3 then
      break
    end
  end
  return DIACRITIC[chars[2]] or 0, DIACRITIC[chars[3]] or 0
end

local function esc(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function colors(group)
  local h = api.nvim_get_hl(0, { name = group, link = false })
  local function hex(n)
    return n and ("#%06x"):format(n)
  end
  return hex(h.fg), hex(h.bg), h.bold
end

-- One view as HTML: rows of spans, plus <img> overlays where Kitty placeholders are.
local function capture(buf, ns, width, height, title)
  local P = draw.palette()
  local rows = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    rows[m[2]] = m[4]
  end
  local html, regions = {}, {}
  for r = 0, height - 1 do
    local d = rows[r]
    local spans, col = {}, d and d.virt_text_win_col or 0
    spans[1] = string.rep(" ", col)
    for _, c in ipairs(d and d.virt_text or {}) do
      local text, group = c[1], type(c[2]) == "table" and c[2][#c[2]] or c[2]
      local fg, bg, bold = colors(group)
      local cells = select(2, text:gsub(PLACEHOLDER, ""))
      if cells > 0 then
        local id = tonumber(fg:sub(2), 16)
        local prow, pcol = placeholder_pos(text)
        regions[id] = regions[id] or { row = r - prow, col = col - pcol, bg = bg }
        text = string.rep(" ", cells)
        fg = nil
      end
      spans[#spans + 1] = ('<span style="%s%s%s">%s</span>'):format(
        fg and ("color:" .. fg .. ";") or "",
        bg and ("background:" .. bg .. ";") or "",
        bold and "font-weight:700;" or "",
        esc(text)
      )
      col = col + vim.fn.strwidth(text)
    end
    spans[#spans + 1] = string.rep(" ", math.max(0, width - col))
    html[#html + 1] = '<div class="row">' .. table.concat(spans) .. "</div>"
  end
  -- larger images first, so a crosshair strip lands on top of its chart
  local order = vim.tbl_keys(regions)
  table.sort(order, function(a, b)
    local ia, ib = images[a], images[b]
    return (ia and ia.cols * ia.rows or 0) > (ib and ib.cols * ib.rows or 0)
  end)
  for _, id in ipairs(order) do
    local reg, img = regions[id], images[id]
    if img then
      -- on the cells' background, as in the terminal, so a crosshair strip covers the chart under it
      html[#html + 1] = ('<img src="data:image/png;base64,%s" style="background:%s;left:calc(%dch + 12px);top:%dpx;width:%dch;height:%dpx">'):format(
        vim.base64.encode(png.encode(img.rgba, img.w, img.h)),
        reg.bg or P.bg,
        reg.col,
        reg.row * 18 + 12,
        img.cols,
        img.rows * 18
      )
    end
  end
  return ('<figure><figcaption>%s</figcaption><div class="panel" style="background:%s;width:calc(%dch + 24px)">%s</div></figure>'):format(
    title,
    P.bg,
    width,
    table.concat(html)
  )
end

local function wait_data()
  if mode == "locked" then
    return
  end
  vim.wait(mode == "sim" and 3000 or 15000, function()
    local sym = S.sym
    return sym
      and store.status.state ~= "loading"
      and store.quotes[sym]
      and store.bars[sym]
      and store.bars[sym]["1D"]
      and store.view(sym, S.period, 40)
  end, 50)
end

local panels = {}
local function shoot(label)
  if S.board.buf and api.nvim_buf_is_valid(S.board.buf) then
    local h = api.nvim_buf_line_count(S.board.buf)
    panels[#panels + 1] = capture(S.board.buf, S.board.ns, S.board.w + 2 * S.board.xpad, h, "Board · " .. label)
  end
end

-- the board, with text blocks, then pixels (opened again: the price's height is fixed when a view opens)
for _, renderer in ipairs { "text blocks", "Kitty graphics" } do
  kitty.enabled = function()
    return renderer == "Kitty graphics"
  end
  require("ticker").open()
  wait_data()
  require("ticker.board").redraw()
  shoot(renderer)
  S.board.cursor = math.floor(S.board.cw * 0.6)
  require("ticker.board").redraw()
  shoot(renderer .. ", crosshair")
  S.board.cursor = nil
  require("ticker").close()
  vim.wait(100)
end

-- the sidebar beside an editor window
for _, label in ipairs { "text blocks", "text blocks, crosshair", "Kitty graphics", "Kitty graphics, crosshair" } do
  kitty.enabled = function()
    return not label:find("text blocks", 1, true)
  end
  require("ticker.sidebar").open()
  wait_data()
  local sb = S.side
  sb.cursor = label:find("crosshair", 1, true) and math.floor(sb.cw * 0.4) or nil
  require("ticker.sidebar").redraw()
  panels[#panels + 1] = capture(sb.buf, sb.ns, sb.W, api.nvim_win_get_height(sb.win), "Sidebar · " .. label)
  require("ticker.sidebar").close()
  vim.wait(100)
end

local f = assert(io.open(out, "w"))
f:write(([[<!doctype html><meta charset="utf-8"><title>Ticker renders</title>
<style>
body{background:#111;color:#bbb;font:13px/1.4 -apple-system,sans-serif;margin:24px;display:flex;flex-wrap:wrap;gap:28px;align-items:flex-start}
figure{margin:0} figcaption{margin:0 0 8px}
.panel{position:relative;padding:12px;font:13px/18px "JetBrainsMono Nerd Font","JetBrainsMono NF","JetBrains Mono",Menlo,monospace;border-radius:6px}
.row{white-space:pre;height:18px} img{position:absolute;image-rendering:auto}
</style>%s]]):format(table.concat(panels, "\n")))
f:close()
print("wrote " .. out .. " (" .. mode .. ", status " .. store.status.state .. ")")
vim.cmd "qa!"
