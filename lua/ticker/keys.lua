-- Your own API keys. Ticker never ships one. Looked up in this order:
--   1. environment: TICKER_ALPACA_KEY_ID / TICKER_ALPACA_SECRET (or Alpaca's own APCA_API_KEY_ID / APCA_API_SECRET_KEY)
--   2. the macOS Keychain: service "ticker.nvim", accounts "alpaca-key-id" and "alpaca-secret"
--   3. stdpath("data")/ticker/credentials.json, written by :Ticker connect, readable only by you (mode 600; on
--      Windows, through your profile folder)
-- Values are never printed: health checks and messages only say where a key was found.
local M = {}

local SERVICE = "ticker.nvim"
local cache = nil

function M.file_path()
  return vim.fs.joinpath(vim.fn.stdpath "data", "ticker", "credentials.json")
end

local function present(v)
  return type(v) == "string" and v ~= "" and v or nil
end

local function from_env()
  local id = present(vim.env.TICKER_ALPACA_KEY_ID) or present(vim.env.APCA_API_KEY_ID)
  local secret = present(vim.env.TICKER_ALPACA_SECRET) or present(vim.env.APCA_API_SECRET_KEY)
  if id and secret then
    return { id = id, secret = secret }, "environment"
  end
end

local function keychain(account)
  if vim.fn.has "mac" == 0 or vim.fn.executable "security" == 0 then
    return nil
  end
  local ok, res = pcall(function()
    return vim
      .system({ "security", "find-generic-password", "-s", SERVICE, "-a", account, "-w" }, { text = true })
      :wait(3000)
  end)
  if ok and res and res.code == 0 then
    return present(vim.trim(res.stdout or ""))
  end
end

local function from_keychain()
  local id = keychain "alpaca-key-id"
  local secret = id and keychain "alpaca-secret"
  if id and secret then
    return { id = id, secret = secret }, "macOS Keychain"
  end
end

local function from_file()
  local path = M.file_path()
  local st = vim.uv.fs_stat(path)
  if not st then
    return nil
  end
  -- Refuse a file that other users could read (any group or other permission bits). Not on Windows, which has no
  -- such bits: libuv reports every file there as readable by all, and chmod only sets the read-only flag. There the
  -- file is private through its folder, in your profile, which by default only you, the system and administrators
  -- can open.
  if vim.fn.has "win32" == 0 and st.mode % 64 ~= 0 then
    return nil, nil, path .. " can be read by other users; run: chmod 600 " .. vim.fn.fnameescape(path)
  end
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local ok, t = pcall(vim.json.decode, f:read "*a")
  f:close()
  local a = ok and type(t) == "table" and type(t.alpaca) == "table" and t.alpaca or nil
  if a and present(a.key_id) and present(a.secret) then
    return { id = a.key_id, secret = a.secret }, "credentials file"
  end
end

-- creds ({ id, secret }) or nil, where they came from, and a problem worth reporting
function M.alpaca()
  if not cache then
    cache = {}
    for _, find in ipairs { from_env, from_keychain, from_file } do
      local creds, source, problem = find()
      if creds or problem then
        cache = { creds = creds, source = source, problem = problem }
        break
      end
    end
  end
  return cache.creds, cache.source, cache.problem
end

function M.reset()
  cache = nil
end

-- Save keys to the credentials file, creating it (and its folder) readable only by you.
function M.save_alpaca(id, secret)
  local path = M.file_path()
  vim.fn.mkdir(vim.fs.dirname(path), "p", 448) -- 0700
  local fd = assert(vim.uv.fs_open(path, "w", 384)) -- 0600
  vim.uv.fs_write(fd, vim.json.encode { alpaca = { key_id = id, secret = secret } })
  vim.uv.fs_close(fd)
  vim.uv.fs_chmod(path, 384)
  M.reset()
  return path
end

-- Remove the credentials file. Keys in the environment or the Keychain are yours to remove.
function M.forget_alpaca()
  local path = M.file_path()
  local removed = vim.uv.fs_stat(path) ~= nil and os.remove(path) ~= nil
  M.reset()
  return removed
end

return M
