-- PlantView.nvim: VimTeX-like PlantUML compilation for Neovim.
if vim.g.loaded_plantview then
  return
end
vim.g.loaded_plantview = true

if vim.fn.has("nvim-0.10") ~= 1 then
  vim.notify("PlantView.nvim requires Neovim 0.10 or newer", vim.log.levels.ERROR)
  return
end

-- Filetype detection. Neovim does not ship PlantUML detection, so register
-- the common extensions, but never override a mapping that already exists
-- (the user's own `vim.filetype.add()` or another plugin's).
local extensions = {}
for _, ext in ipairs({ "puml", "pu", "plantuml", "iuml" }) do
  if vim.filetype.match({ filename = "plantview-probe." .. ext }) == nil then
    extensions[ext] = "plantuml"
  end
end
if next(extensions) then
  vim.filetype.add({ extension = extensions })
end

require("plantview").bootstrap()
