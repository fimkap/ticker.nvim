-- What the views share (the selected symbol and period) and each view's own window state.
return {
  sym = nil,
  period = 1,
  board = {}, -- buf, win, sizes, crosshair (cursor, hover_col)
  side = {}, -- the sidebar's buf, win, sizes, crosshair
}
