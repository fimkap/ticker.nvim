-- Key hints on demand: hidden until you press ? or click the help button, then a ribbon of
-- icon, key and label. Each hint is also a button that does what its key does.
local S = require "ticker.state"
local cfg = require "ticker.config"
local draw = require "ticker.ui.draw"

local M = {}

-- Nerd Font icons (Material Design set), named as in the Nerd Fonts cheat sheet
-- stylua: ignore
local NERD = {
  help    = 0xF0625, -- md-help_circle_outline
  period  = 0xF0679, -- md-calendar_range
  inspect = 0xF01A3, -- md-crosshairs
  next    = 0xF04AD, -- md-skip_next
  symbol  = 0xF04E2, -- md-swap_vertical
  sidebar = 0xF10AB, -- md-dock_right
  board   = 0xF0A1D, -- md-view_dashboard_outline
  connect = 0xF030B, -- md-key_variant
  signup  = 0xF03CC, -- md-open_in_new
  market  = 0xF04E1, -- md-swap_horizontal
  stocks  = 0xF012A, -- md-chart_line
  crypto  = 0xF0813, -- md-bitcoin
  lock    = 0xF0341, -- md-lock_outline
  refresh = 0xF0450, -- md-refresh
  close   = 0xF0156, -- md-close
  back    = 0xF12B7, -- md-keyboard_esc
  alert   = 0xF009C, -- md-bell_outline
  reached = 0xF009E, -- md-bell_ring
  list    = 0xF0279, -- md-format_list_bulleted
}

local function utf8(cp)
  local b = math.floor
  if cp < 0x10000 then
    return string.char(0xE0 + b(cp / 0x1000), 0x80 + b(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  return string.char(0xF0 + b(cp / 0x40000), 0x80 + b(cp / 0x1000) % 0x40, 0x80 + b(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

-- An icon and a space, or nil when icons are off. The space matters: Kitty draws a Nerd Font icon
-- across two cells when the next one is blank, so icons keep their full size.
function M.icon(name)
  if cfg.options.icons and NERD[name] then
    return utf8(NERD[name]) .. " "
  end
end

-- Are the hints showing? Starts from the `hints` option and is shared by the board and the sidebar.
function M.shown()
  if S.hints == nil then
    S.hints = cfg.options.hints == true
  end
  return S.hints
end

function M.toggle()
  S.hints = not M.shown()
  for _, name in ipairs { "ticker.board", "ticker.sidebar" } do
    if package.loaded[name] then
      require(name).hints_changed()
    end
  end
end

-- The chunks of one hint { icon, key, label }. With an action it is a button that lights up when hovered.
function M.chunks(h, act)
  local P, hl = draw.palette(), draw.hl
  local lit = act and vim.g.nvmark_hovered == act.hover.id
  local out = {}
  local icon = M.icon(h.icon)
  if icon then
    out[#out + 1] = { icon, hl(lit and P.accent or P.dim), act }
  end
  out[#out + 1] = { h.key, hl(P.text, nil, true), act }
  out[#out + 1] = { " " .. h.label, hl(lit and P.text or P.dim), act }
  return out
end

-- The help button: a question-mark icon (or "?"), accented while the hints show.
function M.button(act)
  local P = draw.palette()
  local fg = M.shown() and P.accent or vim.g.nvmark_hovered == act.hover.id and P.text or P.dim
  return { M.icon "help" or "? ", draw.hl(fg), act }
end

-- Does hint `h` apply now? `keyless` ones (connect) only without a key; neither they nor `live` ones (market)
-- with simulated prices; no `data` ones (period, inspect, …) while stocks wait for a key.
function M.applies(h)
  local mode = require("ticker.store").mode
  if (h.keyless or h.live) and mode == "sim" or h.data and mode == "locked" then
    return false
  end
  return not (h.keyless and require("ticker.keys").alpaca())
end

-- The widest prefix of `list` (in display order) that fits `width`: hints with the lowest `keep` go first.
function M.fit(list, width, build)
  list = vim.list_slice(list)
  local chunks = build(list)
  while #list > 1 and draw.width(chunks) > width do
    local low = 1
    for i, h in ipairs(list) do
      if (h.keep or 0) < (list[low].keep or 0) then
        low = i
      end
    end
    table.remove(list, low)
    chunks = build(list)
  end
  return chunks
end

return M
