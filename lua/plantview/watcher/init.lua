---@mod plantview.watcher Buffer change detection
---
--- Installs buffer-local autocommands that report changes and writes to the
--- controller. Each buffer gets its own augroup, so detaching is a single,
--- leak-free `nvim_del_augroup_by_id()`.

local M = {}

---@class plantview.WatchHandlers
---@field on_change fun(bufnr: integer)
---@field on_save fun(bufnr: integer)
---@field on_insert_leave fun(bufnr: integer)
---@field on_win_enter fun(bufnr: integer)

---@type table<integer, integer> bufnr -> augroup id
local groups = {}

---@param bufnr integer
---@param handlers plantview.WatchHandlers
function M.attach(bufnr, handlers)
  M.detach(bufnr)
  local group = vim.api.nvim_create_augroup("plantview.buffer." .. bufnr, { clear = true })
  groups[bufnr] = group

  -- BufReadPost covers reloads (`:e!`, 'autoread' after an external change);
  -- the controller ignores it when b:changedtick did not move.
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP", "BufReadPost" }, {
    group = group,
    buffer = bufnr,
    desc = "PlantView: schedule automatic compilation",
    callback = function()
      handlers.on_change(bufnr)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = bufnr,
    desc = "PlantView: compile on save",
    callback = function()
      handlers.on_save(bufnr)
    end,
  })
  vim.api.nvim_create_autocmd("InsertLeave", {
    group = group,
    buffer = bufnr,
    desc = "PlantView: run compilation deferred during insert mode",
    callback = function()
      handlers.on_insert_leave(bufnr)
    end,
  })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    buffer = bufnr,
    desc = "PlantView: restore location list",
    callback = function()
      handlers.on_win_enter(bufnr)
    end,
  })
end

---@param bufnr integer
function M.detach(bufnr)
  local group = groups[bufnr]
  if group then
    groups[bufnr] = nil
    pcall(vim.api.nvim_del_augroup_by_id, group)
  end
end

---@param bufnr integer
---@return boolean
function M.is_attached(bufnr)
  return groups[bufnr] ~= nil
end

return M
