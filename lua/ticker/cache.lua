-- Last known quotes and bars on disk, so a view paints instantly and survives a network outage.
local M = {}

local function path(name)
  return vim.fs.joinpath(vim.fn.stdpath "cache", "ticker", name .. ".json")
end

function M.load(name)
  local f = io.open(path(name), "r")
  if not f then
    return nil
  end
  local ok, t = pcall(vim.json.decode, f:read "*a", { luanil = { object = true, array = true } })
  f:close()
  return ok and type(t) == "table" and t or nil
end

function M.save(name, t)
  local p = path(name)
  vim.fn.mkdir(vim.fs.dirname(p), "p")
  local ok, json = pcall(vim.json.encode, t)
  if not ok then
    return
  end
  local tmp = p .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then
    return
  end
  f:write(json)
  f:close()
  os.rename(tmp, p) -- atomic, so a crash never leaves half a file
end

function M.clear()
  for _, name in ipairs { "crypto", "stocks", "names", "demo" } do -- "demo": the crypto cache's old name
    os.remove(path(name))
  end
end

return M
