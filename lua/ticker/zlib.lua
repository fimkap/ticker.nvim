-- zlib through LuaJIT's FFI (the system library on macOS and Linux). Used to compress Kitty images.
-- Everything degrades gracefully: without zlib, images go uncompressed.
local ffi = require "ffi"

local M = {}
local lib

local function load()
  if lib ~= nil then
    return lib
  end
  lib = false
  pcall(
    ffi.cdef,
    [[
      unsigned long compressBound(unsigned long sourceLen);
      int compress2(unsigned char *dest, unsigned long *destLen, const char *source, unsigned long sourceLen, int level);
      unsigned long crc32(unsigned long crc, const char *buf, unsigned int len);
    ]]
  )
  for _, name in ipairs { "z", "libz.so.1", "libz.dylib" } do
    local ok, l = pcall(ffi.load, name)
    if ok then
      lib = l
      break
    end
  end
  return lib
end

function M.available()
  return load() and true or false
end

-- zlib-compressed data, or nil when zlib isn't usable
function M.compress(data, level)
  local z = load()
  if not z then
    return nil
  end
  local ok, out = pcall(function()
    local bound = z.compressBound(#data)
    local buf = ffi.new("unsigned char[?]", bound)
    local len = ffi.new("unsigned long[1]", bound)
    if z.compress2(buf, len, data, #data, level or 6) ~= 0 then
      return nil
    end
    return ffi.string(buf, len[0])
  end)
  return ok and out or nil
end

function M.crc32(data, crc)
  local z = load()
  return z and tonumber(z.crc32(crc or 0, data, #data)) or nil
end

return M
