-- Minimal, reproducible test environment: no user config, no user plugins.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local plenary = os.getenv("PLENARY_DIR") or (root .. "/.tests/plenary.nvim")

if vim.fn.isdirectory(plenary) == 0 then
  error("plenary.nvim not found at " .. plenary .. " (run `make deps` or set PLENARY_DIR)")
end

vim.opt.runtimepath = { root, plenary, vim.env.VIMRUNTIME }
vim.opt.packpath = {}
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.more = false

vim.cmd("filetype on")
vim.cmd("runtime plugin/plenary.vim")
vim.cmd("runtime plugin/plantview.lua")
