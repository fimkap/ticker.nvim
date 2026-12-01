-- Test environment: the plugin and Volt on the runtimepath, a base46 palette if one is installed.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local volt = vim.env.VOLT or vim.fn.stdpath "data" .. "/lazy/volt"
vim.opt.rtp:prepend(volt)
vim.opt.rtp:prepend(root)
vim.g.base46_cache = vim.env.BASE46_CACHE or (vim.fn.stdpath "data" .. "/base46/")
vim.o.termguicolors = true
vim.o.mouse = "a"
vim.cmd("runtime plugin/ticker.lua")
return { root = root }
