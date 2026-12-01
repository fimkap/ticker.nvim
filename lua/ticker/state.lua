-- What the views share (the selected symbol and period) and each view's own window state.
return {
  sym = nil,
  period = 1,
  hints = nil, -- key hints shown? nil until a view opens, then config.hints, then toggled with ?
  board = {}, -- buf, win, sizes, crosshair (cursor, hover_col)
  side = {}, -- the sidebar's buf, win, sizes, crosshair
}
