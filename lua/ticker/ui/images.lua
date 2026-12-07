-- Kitty images shared by the views: ids, sending, pixel sizes and cleanup.
local M = {}

-- Images by name ("board", "board:hair", "board:mini:SPY", "board:price", …), each owned by a view. An image has
-- two ids used in turn, so a new picture is on screen before the old one is replaced.
local images = {}
local next_slot = 1

-- the image called `name`, created on first use; nil when this Neovim has run out of ids
function M.get(owner, name)
  local img = images[name]
  if not img then
    if next_slot + 1 >= 4096 then
      return nil
    end
    img = { owner = owner, slots = { next_slot, next_slot + 1 }, turn = 1 }
    next_slot = next_slot + 2
    images[name] = img
  end
  return img
end

-- Send new pixels for `img`, shown in cols×rows cells. `key` describes them, so callers can skip unchanged ones.
function M.send(img, rgba, w, h, cols, rows, key)
  local kitty = require "ticker.kitty"
  img.turn = 3 - img.turn
  img.id = kitty.id(img.slots[img.turn])
  kitty.transmit(img.id, rgba, w, h, cols, rows)
  img.key = key
end

-- the colour that carries an image's id in its placeholder cells
function M.color(img)
  return ("#%06x"):format(img.id)
end

-- One string of placeholder cells per row of a cols×rows image.
function M.cells(cols, rows)
  local kitty = require "ticker.kitty"
  local out = {}
  for r = 1, rows do
    local cells = {}
    for c = 1, cols do
      cells[c] = kitty.cell(r - 1, c - 1)
    end
    out[r] = table.concat(cells)
  end
  return out
end

-- Pixel size of cols×rows cells: the terminal's resolution, within a sane cap. The terminal fits an image into its
-- cells keeping its proportions, so an image this size fills them exactly. Each cell gets whole pixels, so a strip
-- of columns cut from an image is exactly as wide as its cells; a scaled-down cell keeps at least the width for its
-- height that kitty.cell_size gives, so the terminal still fits it by width (see kitty.cell_from_winsize).
function M.pixels(cols, rows)
  local cw_px, ch_px = require("ticker.kitty").cell_size()
  local scale = math.min(1, 2400 / (cols * cw_px), 1200 / (rows * ch_px))
  if scale >= 1 then
    return cols * cw_px, rows * ch_px
  end
  local pw = math.max(1, math.floor(cw_px * scale))
  return cols * pw, rows * math.max(1, math.floor(pw * ch_px / cw_px))
end

-- Forget a view's images (it closed). Their ids are kept for when it opens again.
function M.release(owner)
  local kitty = require "ticker.kitty"
  for _, img in pairs(images) do
    if img.owner == owner then
      for _, slot in ipairs(img.slots) do
        kitty.delete(kitty.id(slot))
      end
      img.key, img.id, img.rgba = nil, nil, nil
    end
  end
end

return M
