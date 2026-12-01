if vim.g.loaded_ticker then
  return
end
vim.g.loaded_ticker = 1

-- Nothing else loads until you run the command: no timers, no network.
vim.api.nvim_create_user_command("Ticker", function(o)
  require("ticker").command(o.fargs)
end, {
  nargs = "?",
  complete = function(lead)
    return require("ticker").complete(lead)
  end,
  desc = "Ticker: board | sidebar | connect | disconnect | refresh",
})
