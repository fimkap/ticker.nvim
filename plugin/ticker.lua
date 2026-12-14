if vim.g.loaded_ticker then
  return
end
vim.g.loaded_ticker = 1

-- Nothing else loads until you run the command, no timers and no network, unless you have set price alerts: those
-- are checked from startup. Scheduled, so that your setup() comes first.
vim.schedule(function()
  if vim.uv.fs_stat(vim.fn.stdpath "state" .. "/ticker/alerts.json") then
    require("ticker.alerts").start()
  end
end)

vim.api.nvim_create_user_command("Ticker", function(o)
  require("ticker").command(o.fargs)
end, {
  nargs = "*",
  complete = function(lead, line)
    return require("ticker").complete(lead, line)
  end,
  desc = "Ticker: board | sidebar | stocks | crypto | alert | alerts | connect | disconnect | refresh",
})
