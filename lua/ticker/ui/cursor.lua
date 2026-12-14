-- No terminal cursor in Ticker's windows: nothing in them uses it, so it would sit in a corner as a stray mark.
-- A cursor whose highlight is fully transparent is hidden, and your 'guicursor' comes back when you leave.
-- The board and the sidebar each hide it while they have focus; only the view that hid it last brings it back,
-- so moving from one to the other never shows it in between. It stays visible on the command line, where you type
-- your key or an alert's price.
local api = vim.api

local M = {}
M.HIDDEN = "a:TickerHiddenCursor,c-ci-cr:ver25-Cursor"
local saved, owner

local function define()
  api.nvim_set_hl(0, "TickerHiddenCursor", { blend = 100, nocombine = true })
end

function M.hide(who)
  if not saved then
    saved = vim.o.guicursor
    define()
    vim.o.guicursor = M.HIDDEN
  end
  owner = who
end

function M.show(who)
  if saved and owner == who then
    vim.o.guicursor = saved
    saved, owner = nil, nil
  end
end

-- a theme change clears highlight groups
function M.restyle()
  if saved then
    define()
  end
end

return M
