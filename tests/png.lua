-- A minimal PNG encoder (RGBA, no filtering), for previews of the Kitty images in tests and screenshots.
local zlib = require "ticker.zlib"

local M = {}

local function be32(n)
  return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end

local function chunk(kind, data)
  return be32(#data) .. kind .. data .. be32(zlib.crc32(kind .. data))
end

function M.encode(rgba, w, h)
  local rows = {}
  for y = 0, h - 1 do
    rows[#rows + 1] = "\0" .. rgba:sub(y * w * 4 + 1, (y + 1) * w * 4)
  end
  local ihdr = be32(w) .. be32(h) .. string.char(8, 6, 0, 0, 0) -- 8-bit RGBA
  return "\137PNG\r\n\26\n"
    .. chunk("IHDR", ihdr)
    .. chunk("IDAT", assert(zlib.compress(table.concat(rows), 9)))
    .. chunk("IEND", "")
end

return M
