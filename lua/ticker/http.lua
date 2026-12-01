-- HTTPS GET through curl. The URL and headers reach curl on stdin (`--config -`),
-- so API keys never appear in the process list, in URLs or in logs.
local M = {}

-- Strip control characters (ESC included) from text that came from outside, and cap its length.
function M.clean(s, max)
  max = max or 200
  s = (tostring(s or ""):gsub("[%c\127]", " "))
  return #s > max and s:sub(1, max) .. "…" or s
end

local function quote(s)
  return '"' .. (s:gsub("[%c]", ""):gsub('[\\"]', "\\%0")) .. '"'
end

-- Percent-encode a query value, keeping the characters Alpaca's symbols and timestamps use.
function M.encode(v)
  return (tostring(v):gsub("[^%w%-%._~,/:]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

---@param url string
---@param headers table<string,string>|nil
---@param cb fun(err: {kind: string, status?: integer, msg?: string}|nil, body: table|nil)  runs on the main loop
function M.get(url, headers, cb)
  local cfg = { "url = " .. quote(url) }
  for k, v in pairs(headers or {}) do
    cfg[#cfg + 1] = "header = " .. quote(k .. ": " .. v)
  end

  local cmd = {
    "curl",
    "--silent",
    "--show-error",
    "--compressed",
    "--proto",
    "=https",
    "--max-time",
    "15",
    "--max-filesize",
    "8000000",
    "--write-out",
    "\n%{http_code}",
    "--config",
    "-",
  }

  local function finish(err, body)
    vim.schedule(function()
      cb(err, body)
    end)
  end

  local ok, perr = pcall(vim.system, cmd, { stdin = table.concat(cfg, "\n") .. "\n", text = true }, function(res)
    if res.code ~= 0 then
      return finish { kind = "net", msg = M.clean(res.stderr, 120) }
    end
    local body, status = (res.stdout or ""):match "^(.*)\n(%d%d%d)$"
    status = tonumber(status)
    if not status or status == 0 then
      return finish { kind = "net", msg = "no response" }
    elseif status == 401 or status == 403 then
      return finish { kind = "auth", status = status }
    elseif status == 429 then
      return finish { kind = "rate", status = status }
    elseif status ~= 200 then
      return finish { kind = "http", status = status }
    end
    local okj, data = pcall(vim.json.decode, body, { luanil = { object = true, array = true } })
    if not okj or type(data) ~= "table" then
      return finish { kind = "parse", msg = "unreadable response" }
    end
    finish(nil, data)
  end)

  if not ok then
    finish { kind = "net", msg = M.clean(perr, 120) }
  end
end

return M
