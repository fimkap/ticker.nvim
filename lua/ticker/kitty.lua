-- The Kitty graphics protocol (https://sw.kovidgoyal.net/kitty/graphics-protocol/), as Kitty and Ghostty speak it.
-- Images go to the terminal with nvim_ui_send and appear through Unicode placeholders: text cells holding
-- U+10EEEE plus two diacritics (row, then column) whose foreground colour carries the image id. Being text,
-- placeholders live in Volt's virtual text like everything else, so they redraw, hide and move with the window.
local api = vim.api
local cfg = require "ticker.config"

local M = {}

-- stylua: ignore
local DIACRITICS = {
  0x0305, 0x030D, 0x030E, 0x0310, 0x0312, 0x033D, 0x033E, 0x033F, 0x0346, 0x034A, 0x034B, 0x034C, 0x0350, 0x0351,
  0x0352, 0x0357, 0x035B, 0x0363, 0x0364, 0x0365, 0x0366, 0x0367, 0x0368, 0x0369, 0x036A, 0x036B, 0x036C, 0x036D,
  0x036E, 0x036F, 0x0483, 0x0484, 0x0485, 0x0486, 0x0487, 0x0592, 0x0593, 0x0594, 0x0595, 0x0597, 0x0598, 0x0599,
  0x059C, 0x059D, 0x059E, 0x059F, 0x05A0, 0x05A1, 0x05A8, 0x05A9, 0x05AB, 0x05AC, 0x05AF, 0x05C4, 0x0610, 0x0611,
  0x0612, 0x0613, 0x0614, 0x0615, 0x0616, 0x0617, 0x0657, 0x0658, 0x0659, 0x065A, 0x065B, 0x065D, 0x065E, 0x06D6,
  0x06D7, 0x06D8, 0x06D9, 0x06DA, 0x06DB, 0x06DC, 0x06DF, 0x06E0, 0x06E1, 0x06E2, 0x06E4, 0x06E7, 0x06E8, 0x06EB,
  0x06EC, 0x0730, 0x0732, 0x0733, 0x0735, 0x0736, 0x073A, 0x073D, 0x073F, 0x0740, 0x0741, 0x0743, 0x0745, 0x0747,
  0x0749, 0x074A, 0x07EB, 0x07EC, 0x07ED, 0x07EE, 0x07EF, 0x07F0, 0x07F1, 0x07F3, 0x0816, 0x0817, 0x0818, 0x0819,
  0x081B, 0x081C, 0x081D, 0x081E, 0x081F, 0x0820, 0x0821, 0x0822, 0x0823, 0x0825, 0x0826, 0x0827, 0x0829, 0x082A,
  0x082B, 0x082C, 0x082D, 0x0951, 0x0953, 0x0954, 0x0F82, 0x0F83, 0x0F86, 0x0F87, 0x135D, 0x135E, 0x135F, 0x17DD,
  0x193A, 0x1A17, 0x1A75, 0x1A76, 0x1A77, 0x1A78, 0x1A79, 0x1A7A, 0x1A7B, 0x1A7C, 0x1B6B, 0x1B6D, 0x1B6E, 0x1B6F,
  0x1B70, 0x1B71, 0x1B72, 0x1B73, 0x1CD0, 0x1CD1, 0x1CD2, 0x1CDA, 0x1CDB, 0x1CE0, 0x1DC0, 0x1DC1, 0x1DC3, 0x1DC4,
  0x1DC5, 0x1DC6, 0x1DC7, 0x1DC8, 0x1DC9, 0x1DCB, 0x1DCC, 0x1DD1, 0x1DD2, 0x1DD3, 0x1DD4, 0x1DD5, 0x1DD6, 0x1DD7,
  0x1DD8, 0x1DD9, 0x1DDA, 0x1DDB, 0x1DDC, 0x1DDD, 0x1DDE, 0x1DDF, 0x1DE0, 0x1DE1, 0x1DE2, 0x1DE3, 0x1DE4, 0x1DE5,
  0x1DE6, 0x1DFE, 0x20D0, 0x20D1, 0x20D4, 0x20D5, 0x20D6, 0x20D7, 0x20DB, 0x20DC, 0x20E1, 0x20E7, 0x20E9, 0x20F0,
  0x2CEF, 0x2CF0, 0x2CF1, 0x2DE0, 0x2DE1, 0x2DE2, 0x2DE3, 0x2DE4, 0x2DE5, 0x2DE6, 0x2DE7, 0x2DE8, 0x2DE9, 0x2DEA,
  0x2DEB, 0x2DEC, 0x2DED, 0x2DEE, 0x2DEF, 0x2DF0, 0x2DF1, 0x2DF2, 0x2DF3, 0x2DF4, 0x2DF5, 0x2DF6, 0x2DF7, 0x2DF8,
  0x2DF9, 0x2DFA, 0x2DFB, 0x2DFC, 0x2DFD, 0x2DFE, 0x2DFF, 0xA66F, 0xA67C, 0xA67D, 0xA6F0, 0xA6F1, 0xA8E0, 0xA8E1,
  0xA8E2, 0xA8E3, 0xA8E4, 0xA8E5, 0xA8E6, 0xA8E7, 0xA8E8, 0xA8E9, 0xA8EA, 0xA8EB, 0xA8EC, 0xA8ED, 0xA8EE, 0xA8EF,
  0xA8F0, 0xA8F1, 0xAAB0, 0xAAB2, 0xAAB3, 0xAAB7, 0xAAB8, 0xAABE, 0xAABF, 0xAAC1, 0xFE20, 0xFE21, 0xFE22, 0xFE23,
  0xFE24, 0xFE25, 0xFE26, 0x10A0F, 0x10A38, 0x1D185, 0x1D186, 0x1D187, 0x1D188, 0x1D189, 0x1D1AA, 0x1D1AB,
  0x1D1AC, 0x1D1AD, 0x1D242, 0x1D243, 0x1D244,
}
M.MAX_CELLS = #DIACRITICS -- the largest row or column number a placeholder can address

local function utf8(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  elseif cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  return string.char(
    0xF0 + math.floor(cp / 0x40000),
    0x80 + math.floor(cp / 0x1000) % 0x40,
    0x80 + math.floor(cp / 0x40) % 0x40,
    0x80 + cp % 0x40
  )
end
M.utf8 = utf8

local PLACEHOLDER = utf8(0x10EEEE)
local D = {}
for i, cp in ipairs(DIACRITICS) do
  D[i] = utf8(cp)
end

-- the placeholder for cell (row, col), both counted from 0
function M.cell(row, col)
  return PLACEHOLDER .. D[row + 1] .. D[col + 1]
end

---------------------------------------------------------------- talking to the terminal

M.sent = nil -- tests set this to a table to capture what would be sent

function M.send(data)
  if M.sent then
    M.sent[#M.sent + 1] = data
    return
  end
  pcall(api.nvim_ui_send, data)
end

local function apc(control, payload)
  return "\27_G" .. control .. (payload and (";" .. payload) or "") .. "\27\\"
end
M.apc = apc

---------------------------------------------------------------- support

local decided -- { ok = boolean, why = string }

local function tui()
  for _, ui in ipairs(api.nvim_list_uis()) do
    if ui.stdout_tty then
      return ui
    end
  end
end

-- Should charts be drawn with pixels? Decided once per session (and again after :Ticker reset).
function M.enabled()
  if not decided then
    decided = M.detect()
  end
  return decided.ok
end

function M.why()
  if not decided then
    decided = M.detect()
  end
  return decided.why
end

function M.reset()
  decided = nil
end

function M.detect()
  local mode = cfg.options.renderer
  if mode == "blocks" then
    return { ok = false, why = 'renderer = "blocks"' }
  elseif not api.nvim_ui_send then
    return { ok = false, why = "needs Neovim 0.12 (nvim_ui_send)" }
  elseif not vim.o.termguicolors then
    return { ok = false, why = "needs termguicolors (the image id travels in the text colour)" }
  elseif vim.o.ambiwidth ~= "single" then
    return { ok = false, why = "needs ambiwidth=single (placeholders must be one cell wide)" }
  end
  local ui = tui()
  if not ui then
    return { ok = false, why = "no terminal UI attached" }
  end
  if mode == "kitty" then
    return { ok = true, why = 'renderer = "kitty"' }
  end
  if vim.env.TMUX or vim.env.ZELLIJ then
    return { ok = false, why = 'inside a multiplexer; set renderer = "kitty" if it passes graphics through' }
  end
  local term, prog = ui.term_name or vim.env.TERM or "", vim.env.TERM_PROGRAM or ""
  if vim.env.KITTY_WINDOW_ID or term == "xterm-kitty" then
    return { ok = true, why = "Kitty" }
  elseif prog == "ghostty" or term == "xterm-ghostty" or vim.env.GHOSTTY_RESOURCES_DIR then
    return { ok = true, why = "Ghostty" }
  end
  return {
    ok = false,
    why = ("%s doesn't support Kitty graphics with placeholders"):format(prog ~= "" and prog or term),
  }
end

-- Ask the terminal whether it understands the protocol. The answer only feeds :checkhealth;
-- detection above relies on the terminal's identity, which is known at once.
M.probe_result = nil
function M.probe()
  if not tui() or not api.nvim_ui_send then
    return
  end
  local id = 1 + vim.fn.getpid() % 4000
  M.probe_result = "no answer"
  api.nvim_create_autocmd("TermResponse", {
    group = api.nvim_create_augroup("TickerKittyProbe", {}),
    callback = function(ev)
      local seq = type(ev.data) == "table" and ev.data.sequence or vim.v.termresponse or ""
      if seq:find("Gi=" .. id .. ";OK", 1, true) then
        M.probe_result = "OK"
        return true
      elseif seq:find("Gi=" .. id .. ";", 1, true) then
        M.probe_result = "error: " .. require("ticker.http").clean(seq:match ";(.*)$", 60)
        return true
      end
    end,
  })
  M.send(apc(("i=%d,s=1,v=1,a=q,t=d,f=24"):format(id), "AAAA"))
end

---------------------------------------------------------------- cell size

-- The terminal device of the process drawing Neovim's UI. Plugins run in Neovim's server process, which has no
-- terminal of its own: the TUI is a separate process (the server's parent) that reports its pid when it attaches.
-- Returns a path like "/dev/ttys005", or nil.
function M.tty_name(name)
  name = vim.trim(name or "")
  if name:match "^tty[%w]+$" or name:match "^pts/%d+$" then
    return "/dev/" .. name
  end
end

local function ui_tty()
  local ui = tui()
  if not ui or not ui.chan then
    return nil
  end
  local ok, info = pcall(api.nvim_get_chan_info, ui.chan)
  local pid = ok and info.stream == "stdio" and vim.tbl_get(info, "client", "attributes", "pid")
  if type(pid) ~= "number" then
    return nil
  end
  if jit.os == "Linux" then
    local link = vim.uv.fs_readlink(("/proc/%d/fd/1"):format(pid))
    return link and link:match "^/dev/pts/%d+$" and link or nil
  end
  -- io.popen blocks without running the event loop, so nothing redraws while a view is drawing
  local ps = io.popen(("ps -o tty= -p %d 2>/dev/null"):format(pid))
  if not ps then
    return nil
  end
  local out = ps:read "*a"
  ps:close()
  return M.tty_name(out)
end

local cell, tty_path
M.cell_source = nil -- where the cell size came from: a tty path, or nil when it is a guess

-- One cell's pixel size from a terminal's size in cells and in pixels, or nil if they make no sense.
-- Terminals draw cells of whole pixels, but not all of them report just the grid: Ghostty includes the space left
-- over at the right and bottom (less than a cell), so a plain division comes out a fraction too large. The terminal
-- fits each image into its cells keeping its proportions; an image a little too tall for them is shrunk to their
-- height and centred, by a margin that grows with its width, so the crosshair strip would no longer line up with
-- the chart under it. Hence the width is rounded down, never below the true one, and the height is the smallest
-- whole number the size allows, never above the true one: any error leaves an image a little too wide, which the
-- terminal fits by its width, scaling and placing the chart and the strip alike. Both are exact unless a cell is
-- taller than there are rows, or wider than there are columns. Kitty (`exact`) reports just the grid.
function M.cell_from_winsize(cols, rows, xpixel, ypixel, exact)
  if exact and xpixel % cols == 0 and ypixel % rows == 0 then
    return xpixel / cols, ypixel / rows
  end
  local w, h = math.floor(xpixel / cols), math.floor(ypixel / (rows + 1)) + 1
  if w < 1 or h < 1 or h > ypixel / rows then
    return nil -- e.g. the 1×1 px size Ghostty gives a new terminal until it knows its own
  end
  return w, h
end

-- Kitty itself, rather than another terminal that speaks its protocol
local function in_kitty()
  local ui = tui()
  return vim.env.KITTY_WINDOW_ID ~= nil or ((ui and ui.term_name) or vim.env.TERM or "") == "xterm-kitty"
end

-- Pixel size of one terminal cell, from TIOCGWINSZ on the UI's terminal. Falls back to a guess of 10×20, which
-- leaves images soft and slightly letterboxed.
function M.cell_size()
  if cell then
    return cell[1], cell[2]
  end
  cell, M.cell_source = { 10, 20 }, nil
  local ok, ffi = pcall(require, "ffi")
  if not ok then
    return cell[1], cell[2]
  end
  pcall(ffi.cdef, "struct ticker_winsize { unsigned short row, col, xpixel, ypixel; };")
  pcall(ffi.cdef, "int open(const char *path, int flags, ...);")
  pcall(ffi.cdef, "int close(int fd);")
  pcall(ffi.cdef, "int ioctl(int fd, unsigned long request, ...);")
  local linux = jit.os == "Linux"
  local req = linux and 0x5413 or 0x40087468
  local flags = linux and (0x100 + 0x800) or (0x20000 + 0x4) -- read-only, O_NOCTTY, O_NONBLOCK

  local function read(path)
    local size
    pcall(function()
      local fd = ffi.C.open(path, flags)
      if fd < 0 then
        return
      end
      local ws = ffi.new "struct ticker_winsize"
      local rc = ffi.C.ioctl(fd, req, ws)
      ffi.C.close(fd)
      if rc == 0 and ws.col > 0 and ws.row > 0 and ws.xpixel > 0 and ws.ypixel > 0 then
        local w, h = M.cell_from_winsize(ws.col, ws.row, ws.xpixel, ws.ypixel, in_kitty())
        size = w and { w, h }
      end
    end)
    return size
  end

  -- /dev/tty when Neovim runs in one process; else the UI's terminal, looked up once per session
  local size = read "/dev/tty"
  local source = size and "/dev/tty"
  if not size then
    if tty_path == nil then
      tty_path = ui_tty() or false
    end
    size = tty_path and read(tty_path)
    source = size and tty_path
  end
  if size then
    cell, M.cell_source = size, source
  end
  return cell[1], cell[2]
end

function M.forget_cell_size()
  cell = nil
end

---------------------------------------------------------------- images

local base = (vim.fn.getpid() % 4000 + 1) * 4096 -- keeps ids distinct between Neovim instances, below 2^24
local used = {}

-- a fresh image id; ids stay under 2^24 so they fit in a 24-bit colour
function M.id(slot)
  return base + slot
end

-- Send an RGBA image and create a virtual placement `cols`×`rows` cells big for placeholders to show.
function M.transmit(id, rgba, w, h, cols, rows)
  local zlib = require "ticker.zlib"
  local packed = zlib.compress(rgba)
  local b64 = vim.base64.encode(packed or rgba)
  local control = ("a=T,U=1,q=2,f=32,s=%d,v=%d,i=%d,c=%d,r=%d%s"):format(w, h, id, cols, rows, packed and ",o=z" or "")
  local parts = { apc(("a=d,d=I,i=%d,q=2"):format(id)) } -- replace whatever had this id
  local pos, n = 1, #b64
  while pos <= n do
    local chunk = b64:sub(pos, pos + 4095)
    pos = pos + 4096
    local more = pos <= n and 1 or 0
    parts[#parts + 1] = apc((control and (control .. ",") or "q=2,") .. "m=" .. more, chunk)
    control = nil
  end
  M.send(table.concat(parts))
  used[id] = true
end

function M.delete(id)
  if used[id] then
    M.send(apc(("a=d,d=I,i=%d,q=2"):format(id)))
    used[id] = nil
  end
end

function M.delete_all()
  for id in pairs(used) do
    M.delete(id)
  end
end

api.nvim_create_autocmd("VimLeavePre", {
  group = api.nvim_create_augroup("TickerKitty", {}),
  callback = M.delete_all,
})
api.nvim_create_autocmd("VimResized", {
  group = "TickerKitty",
  callback = M.forget_cell_size,
})

return M
