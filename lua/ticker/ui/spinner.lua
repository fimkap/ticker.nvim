-- A braille spinner for whatever is loading. A view asks for a frame while it draws something that is loading;
-- a timer then redraws the sections that asked, about 12 times a second, and stops by itself once none ask.
local M = {}

local FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local STEP = 80 -- ms per frame

local timer
local asked = {} -- view module ("ticker.board", "ticker.sidebar") -> section names that drew a frame since the last tick

-- The frame to draw now in section `section` of view `view`. Every spinner shows the same frame.
function M.frame(view, section)
  asked[view] = asked[view] or {}
  asked[view][section] = true
  if not timer then
    timer = vim.uv.new_timer()
    timer:start(STEP, STEP, vim.schedule_wrap(M.tick))
  end
  return FRAMES[math.floor(vim.uv.now() / STEP) % #FRAMES + 1]
end

-- Redraw what spun since the last tick; drawing it asks again while it is still loading.
function M.tick()
  local due = asked
  asked = {}
  if next(due) == nil then
    return M.stop()
  end
  for view, sections in pairs(due) do
    if package.loaded[view] then
      require(view).redraw_sections(vim.tbl_keys(sections))
    end
  end
end

function M.running()
  return timer ~= nil
end

function M.stop()
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
  asked = {}
end

return M
