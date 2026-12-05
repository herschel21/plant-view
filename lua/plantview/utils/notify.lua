---@mod plantview.utils.notify Notification helpers
---
--- Thin wrapper around `vim.notify` that is safe to call from fast event
--- contexts (libuv callbacks) and always identifies PlantView as the source.

local logger = require("plantview.utils.logger")

local M = {}

local PREFIX = "PlantView: "

---@param msg string
---@param level integer vim.log.levels.*
function M.notify(msg, level)
  level = level or vim.log.levels.INFO
  if level >= vim.log.levels.ERROR then
    logger.error("%s", msg)
  elseif level >= vim.log.levels.WARN then
    logger.warn("%s", msg)
  else
    logger.info("%s", msg)
  end
  local function send()
    vim.notify(PREFIX .. msg, level, { title = "PlantView" })
  end
  if vim.in_fast_event() then
    vim.schedule(send)
  else
    send()
  end
end

function M.info(msg)
  M.notify(msg, vim.log.levels.INFO)
end

function M.warn(msg)
  M.notify(msg, vim.log.levels.WARN)
end

function M.error(msg)
  M.notify(msg, vim.log.levels.ERROR)
end

return M
