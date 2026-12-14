-- Mouse behaviour needs Neovim's event loop, so this runs as a startup script, not with -l:
--   nvim --headless --clean -c "luafile tests/mouse.lua"     (tests/run.sh runs it)
-- Results go to $TICKER_MOUSE_OUT (or stdout) and Neovim exits with 0 when everything passed.
local env = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/env.lua")
local api = vim.api
local results, ok_all = {}, true

local function check(name, cond, detail)
  ok_all = ok_all and cond and true or false
  results[#results + 1] = (cond and "ok   " or "FAIL ") .. name .. (detail and (" (" .. tostring(detail) .. ")") or "")
end

local function finish()
  local out = table.concat(results, "\n") .. "\n"
  local path = vim.env.TICKER_MOUSE_OUT
  if path then
    local f = io.open(path, "w")
    f:write(out)
    f:close()
  else
    io.stdout:write(out)
  end
  vim.cmd(ok_all and "qa!" or "cq!")
end

vim.o.columns, vim.o.lines = 140, 50
vim.cmd "enew"
api.nvim_win_set_height(0, vim.o.lines - 2)
local main = api.nvim_get_current_win()
require("ticker").setup { provider = "sim", renderer = "blocks" }
local S, store = require "ticker.state", require "ticker.store"
require("ticker").sidebar()

-- the sidebar's lines by buffer row (0-based)
local function side_lines()
  local out = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(S.side.buf, S.side.ns, 0, -1, { details = true })) do
    out[m[2]] = table.concat(vim.tbl_map(function(c)
      return c[1]
    end, m[4].virt_text or {}))
  end
  return out
end

local function click(row, col)
  api.nvim_input_mouse("left", "press", "", 0, row, col)
  api.nvim_input_mouse("left", "release", "", 0, row, col)
end

-- the help button sits at the right end of the source line: icon, space, margin
local function click_help()
  local pos = api.nvim_win_get_position(S.side.win)
  for line, text in pairs(side_lines()) do
    if text:find("simulated data", 1, true) then
      click(pos[1] + line, pos[2] + S.side.W - 3)
    end
  end
end

-- click the hint button with this text, such as "Esc back"
local function click_hint(label)
  local pos = api.nvim_win_get_position(S.side.win)
  for line, text in pairs(side_lines()) do
    local at = text:find(label, 1, true)
    if at then
      click(pos[1] + line, pos[2] + vim.fn.strdisplaywidth(text:sub(1, at - 1)))
    end
  end
end

local popup = require "ticker.ui.popup"
local function alert(sym)
  return { sym = sym, market = "sim", price = 100, at = 101, dir = "above", fired = os.time() }
end

-- a mouse event on the i-th popup's first line
local popup_at
local function hit_popup(button, action, i)
  vim.cmd "redraw" -- a float has no place on the screen until it is drawn
  local win = popup.windows()[i]
  popup_at = win and api.nvim_win_get_position(win) or popup_at
  api.nvim_input_mouse(button, action, "", 0, popup_at[1] + 1, popup_at[2] + 4)
end

local steps = {
  function()
    check("sidebar open without focus", api.nvim_get_current_win() == main)
    -- hover the QQQ row: the 2nd symbol, on buffer line 4
    local pos = api.nvim_win_get_position(S.side.win)
    S.qqq = { pos[1] + 3, pos[2] + 4 }
    api.nvim_input_mouse("move", "", "", 0, S.qqq[1], S.qqq[2])
  end,
  function()
    check("hovering a row marks it", vim.g.nvmark_hovered == "sbrow_QQQ", vim.g.nvmark_hovered)
    click(S.qqq[1], S.qqq[2])
  end,
  function()
    check("clicking a row selects it", S.sym == "QQQ", S.sym)
    check("and focuses the sidebar, like any window", api.nvim_get_current_win() == S.side.win)
    check("which hides the cursor and brightens the row", vim.o.guicursor == require("ticker.ui.cursor").HIDDEN and S.side.focused)
    api.nvim_feedkeys(vim.keycode "<Esc>", "xt", false)
    check("Esc goes back to the code window", api.nvim_get_current_win() == main, api.nvim_get_current_win())
    -- move away: the hover highlight clears
    api.nvim_input_mouse("move", "", "", 0, 5, 5)
  end,
  function()
    check("leaving clears the hover", vim.g.nvmark_hovered == nil, vim.g.nvmark_hovered)
    -- click the 5Y period
    local pos = api.nvim_win_get_position(S.side.win)
    local buf_line
    for _, m in ipairs(api.nvim_buf_get_extmarks(S.side.buf, S.side.ns, 0, -1, { details = true })) do
      local text = table.concat(vim.tbl_map(function(c)
        return c[1]
      end, m[4].virt_text or {}))
      if text:find "5Y" and text:find "1D" then
        buf_line = m[2]
      end
    end
    local slot = math.floor(S.side.cw / 6)
    S.p5 = { pos[1] + buf_line, pos[2] + 1 + 5 * slot + 2 }
    click(S.p5[1], S.p5[2])
  end,
  function()
    check("clicking a period selects it", S.period == 6, S.period)
    click_help()
  end,
  function()
    check("the help button shows the hints", S.hints == true, S.hints)
    local all = table.concat(vim.tbl_values(side_lines()), "\n")
    check("the hints are drawn", all:find("j k symbol", 1, true) ~= nil)
    check("focus is in the sidebar after the clicks", api.nvim_get_current_win() == S.side.win)
    click_hint "Esc back"
  end,
  function()
    check("the Esc button goes back to your code", api.nvim_get_current_win() == main, api.nvim_get_current_win())
    click_help()
  end,
  function()
    check("clicking it again hides them", S.hints == false, S.hints)
    -- keyboard: enter the sidebar and use j
    api.nvim_set_current_win(S.side.win)
    api.nvim_feedkeys("j", "xt", false)
  end,
  function()
    check("j selects the next symbol", S.sym == "NVDA", S.sym)
    -- back to your code, then into the sidebar with the mouse, and close it from the keyboard
    api.nvim_feedkeys(vim.keycode "<Esc>", "xt", false)
    click(S.qqq[1], S.qqq[2])
  end,
  function()
    check("a click from your code focuses the sidebar", api.nvim_get_current_win() == S.side.win)
    api.nvim_feedkeys("q", "xt", false)
  end,
  function()
    check("q then closes the sidebar", not (S.side.win and api.nvim_win_is_valid(S.side.win)))
    check("feed stops", not store.running())
    -- an alert's popup, while you type
    api.nvim_feedkeys("ihello", "n", false)
    popup.show { alert "AAPL", alert "AMD" }
  end,
  function()
    check("a popup leaves you typing", api.nvim_get_mode().mode == "i" and api.nvim_get_current_win() == main)
    check("two alerts, two popups", #popup.windows() == 2)
    hit_popup("move", "", 1)
  end,
  function()
    if vim.fn.has "nvim-0.11" == 1 then -- before, a right click is Neovim's own menu
      hit_popup("right", "press", 1)
      hit_popup("right", "release", 1)
    end
  end,
  function()
    if vim.fn.has "nvim-0.11" == 1 then
      check("a right click closes only that one", #popup.windows() == 1)
      check("and you type on, in the same place", api.nvim_get_mode().mode == "i" and api.nvim_get_current_win() == main)
    end
    hit_popup("left", "press", #popup.windows())
    hit_popup("left", "release", #popup.windows())
  end,
  function()
    check("a click closes it", #popup.windows() == (vim.fn.has "nvim-0.11" == 1 and 0 or 1))
    popup.clear()
    check("and opens the board on its symbol", S.sym == "AMD" and api.nvim_get_current_win() == S.board.win, S.sym)
    check("in normal mode, for the board's keys", api.nvim_get_mode().mode == "n", api.nvim_get_mode().mode)
    check("what you typed is there", api.nvim_buf_get_lines(api.nvim_win_get_buf(main), 0, 1, false)[1] == "hello")
    popup.show { alert "MSFT" }
  end,
  function()
    hit_popup("left", "press", 1)
    hit_popup("left", "release", 1)
  end,
  function()
    check("with the board open, it switches", S.sym == "MSFT" and api.nvim_get_current_win() == S.board.win, S.sym)
    api.nvim_feedkeys("q", "xt", false)
  end,
  function()
    check("the board closes as usual", not (S.board.win and api.nvim_win_is_valid(S.board.win)))
    check("back to your code", api.nvim_get_current_win() == main)
    finish()
  end,
}

local i = 0
local function run()
  i = i + 1
  local ok, err = pcall(steps[i])
  if not ok then
    check("step " .. i, false, err)
    return finish()
  end
  if i < #steps then
    vim.defer_fn(run, 250)
  end
end
vim.defer_fn(run, 800)
vim.defer_fn(function()
  check("finished in time", false)
  finish()
end, 15000)
