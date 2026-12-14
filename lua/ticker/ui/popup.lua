-- The popup for a price alert that was reached: a small card in the top-right corner, over whatever you are doing.
-- It never takes the cursor and goes by itself. Clicking it opens the board on its symbol; a right click closes it
-- (since Neovim 0.11; before, that opens Neovim's own menu, as anywhere).
-- Several stack, the newest at the bottom.
local api = vim.api
local draw = require "ticker.ui.draw"

local M = {}

M.SECONDS = 10 -- how long one stays
local ROWS = 4 -- of a card: two lines and the border
local ns = api.nvim_create_namespace "ticker_popup"
local key_ns = api.nvim_create_namespace "ticker_popup_keys"
local group
local cards = {} -- { win, buf, alert or nil, count, hot }, from the top down

-- Since 0.11 a window can take clicks without being one you can enter, and a click can be kept from Neovim.
local NEW = vim.fn.has "nvim-0.11" == 1

---------------------------------------------------------------- drawing

-- A card's two lines as chunks: the bell, what happened, and below it the alert's price and the time.
local function content(card, bg)
  local P, hl = draw.palette(), draw.hl
  local alerts, fmt = require "ticker.alerts", require "ticker.format"
  local bell = require("ticker.ui.hints").icon "reached" or "! "
  local f = card.alert
  local first, second
  if f then
    local up = f.dir == "above"
    first = {
      { f.sym:match "^[^/]+", hl(P.text, bg, true) },
      { up and " rose to " or " fell to ", hl(P.text, bg) },
      { fmt.price(f.at, f.price), hl(up and P.up or P.down, bg, true) },
    }
    second = "alert at " .. fmt.price(f.price)
    if f.now and (up and f.now < f.price or not up and f.now > f.price) then
      second = second .. " · now " .. fmt.price(f.now, f.price)
    end
    second = second .. " · " .. alerts.when(f)
  else
    first = { { ("%d more price alerts"):format(card.count), hl(P.text, bg, true) } }
    second = "the bells show which"
  end
  table.insert(first, 1, { " " .. bell .. " ", hl(P.warn, bg) })
  local indent = draw.strw(first[1][1])
  first[#first + 1] = { " ", hl(nil, bg) }
  return { first, { { string.rep(" ", indent) .. second .. " ", hl(P.dim, bg) } } }
end

local function render(card)
  local P = draw.palette()
  local bg = card.hot and P.card_hover or P.card
  local lines, text = content(card, bg), {}
  for i, chunks in ipairs(lines) do
    text[i] = table.concat(vim.tbl_map(function(c)
      return c[1]
    end, chunks))
  end
  api.nvim_buf_set_lines(card.buf, 0, -1, false, text)
  api.nvim_buf_clear_namespace(card.buf, ns, 0, -1)
  for i, chunks in ipairs(lines) do
    local col = 0
    for _, c in ipairs(chunks) do
      api.nvim_buf_set_extmark(card.buf, ns, i - 1, col, { end_col = col + #c[1], hl_group = c[2] })
      col = col + #c[1]
    end
  end
  card.w = math.min(math.max(draw.strw(text[1]), draw.strw(text[2])), vim.o.columns - 4)
  if card.win then
    vim.wo[card.win].winhighlight = ("NormalFloat:%s,FloatBorder:%s"):format(draw.hl(nil, bg), draw.hl(P.warn, bg))
  end
end

-- Where the cards hang from: below the tab line, at the right edge, or beside the sidebar when that is there.
local function corner()
  local tabs = vim.o.showtabline == 2 or vim.o.showtabline == 1 and #api.nvim_list_tabpages() > 1
  local col = vim.o.columns - 1
  local side = require("ticker.state").side.win
  if side and api.nvim_win_is_valid(side) and api.nvim_win_get_tabpage(side) == api.nvim_get_current_tabpage() then
    local left = api.nvim_win_get_position(side)[2]
    if left > vim.o.columns / 2 then
      col = left - 1
    end
  end
  return tabs and 1 or 0, col
end

local function place(card, i)
  local row, col = corner()
  return {
    relative = "editor",
    anchor = "NE",
    row = row + (i - 1) * ROWS,
    col = math.max(col, card.w + 2),
    width = card.w,
    height = 2,
  }
end

local function stack()
  for i, card in ipairs(cards) do
    if api.nvim_win_is_valid(card.win) then
      api.nvim_win_set_config(card.win, place(card, i))
    end
  end
end

---------------------------------------------------------------- closing and clicking

local function close(card)
  for i, c in ipairs(cards) do
    if c == card then
      table.remove(cards, i)
      if api.nvim_win_is_valid(card.win) then
        api.nvim_win_close(card.win, true)
      end
      stack()
      break
    end
  end
  if #cards == 0 and group then
    vim.on_key(nil, key_ns)
    api.nvim_del_augroup_by_id(group)
    group = nil
  end
end

function M.clear()
  while cards[1] do
    close(cards[1])
  end
end

-- Show the alert's symbol on the board, in its market.
local function open(f)
  local mode = api.nvim_get_mode().mode
  if mode:find "^[cr!]" or vim.fn.getcmdwintype() ~= "" then
    return -- in the middle of a command: the click only closes the popup
  end
  if mode:find "^[iRt]" then
    vim.cmd.stopinsert() -- the board's keys are for normal mode
  end
  if f and not require("ticker.alerts").listed(f.sym) then
    return -- nothing to show: it is on no watchlist
  end
  require("ticker.ui").show(f and f.sym, f and f.market)
end

local keys = {}
for _, name in ipairs { "MouseMove", "LeftMouse", NEW and "RightMouse" or nil } do
  keys[vim.keycode("<" .. name .. ">")] = name
end

local function on_key(key)
  local name = keys[key]
  if not name then
    return
  end
  local win, hit = vim.fn.getmousepos().winid, nil
  for _, card in ipairs(cards) do
    local hot = card.win == win
    hit = hit or hot and card
    if name == "MouseMove" and hot ~= (card.hot or false) then
      card.hot = hot
      vim.schedule(function()
        if api.nvim_win_is_valid(card.win) then
          render(card)
        end
      end)
    end
  end
  if not hit or name == "MouseMove" then
    return
  end
  local from = api.nvim_get_current_win()
  vim.schedule(function()
    close(hit)
    if api.nvim_win_is_valid(from) and api.nvim_get_current_win() ~= from then
      api.nvim_set_current_win(from) -- before 0.11 the click has entered the popup
    end
    if name == "LeftMouse" then
      open(hit.alert)
    end
  end)
  return "" -- the click was for the popup, not for what is under it (0.11+)
end

---------------------------------------------------------------- showing

local function add(card)
  card.buf = api.nvim_create_buf(false, true)
  vim.bo[card.buf].bufhidden = "wipe"
  render(card)
  local config = vim.tbl_extend("error", place(card, #cards + 1), {
    style = "minimal",
    border = "rounded",
    focusable = not NEW,
    zindex = 60, -- over the board
    noautocmd = true,
  })
  if NEW then
    config.mouse = true
  end
  local ok, win = pcall(api.nvim_open_win, card.buf, false, config)
  if not ok then -- no window can open now (in the command-line window, say); the line at the bottom stands
    api.nvim_buf_delete(card.buf, { force = true })
    return
  end
  card.win = win
  vim.wo[win].wrap = false
  render(card)
  cards[#cards + 1] = card
  vim.defer_fn(function()
    close(card)
  end, M.SECONDS * 1000)
end

-- Show these fired alerts. What doesn't fit the screen's height is counted on the last card.
function M.show(list)
  require("ticker.ui").watch_theme()
  local max = math.max(1, math.min(4, math.floor((vim.o.lines - 4) / ROWS)))
  local shown = #list > max and max - 1 or #list
  while #cards > 0 and #cards + math.min(#list, max) > max do
    close(cards[1])
  end
  for i = 1, shown do
    add { alert = list[i] }
  end
  if shown < #list then
    add { count = #list - shown }
  end
  if #cards > 0 and not group then
    group = api.nvim_create_augroup("TickerPopup", {})
    api.nvim_create_autocmd("VimResized", { group = group, callback = stack })
    vim.on_key(on_key, key_ns)
  end
end

function M.restyle()
  for _, card in ipairs(cards) do
    if api.nvim_win_is_valid(card.win) then
      render(card)
    end
  end
end

-- the open cards' windows, for the tests
function M.windows()
  return vim.tbl_map(function(card)
    return card.win
  end, cards)
end

return M
