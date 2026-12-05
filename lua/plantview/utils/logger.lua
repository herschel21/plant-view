---@mod plantview.utils.logger In-memory ring-buffer logger
---
--- Every message is kept in a bounded in-memory ring buffer (shown by
--- `:PlantViewInfo`). When `debug = true` messages are additionally appended
--- to `stdpath("log")/plantview.log`.

local M = {}

local MAX_ENTRIES = 200

---@type string[]
local entries = {}
local file_enabled = false

local levels = { "DEBUG", "INFO", "WARN", "ERROR" }

---@return string
function M.file_path()
  return vim.fn.stdpath("log") .. "/plantview.log"
end

---@param enabled boolean
function M.set_file_logging(enabled)
  file_enabled = enabled
end

---@param level integer 1..4
---@param fmt string
---@param ... any
local function log(level, fmt, ...)
  local ok, msg = pcall(string.format, fmt, ...)
  if not ok then
    msg = fmt
  end
  local line = ("%s [%s] %s"):format(os.date("%H:%M:%S"), levels[level], msg)
  entries[#entries + 1] = line
  if #entries > MAX_ENTRIES then
    table.remove(entries, 1)
  end
  if file_enabled then
    local fh = io.open(M.file_path(), "a")
    if fh then
      fh:write(os.date("%Y-%m-%d ") .. line .. "\n")
      fh:close()
    end
  end
end

function M.debug(fmt, ...)
  log(1, fmt, ...)
end
function M.info(fmt, ...)
  log(2, fmt, ...)
end
function M.warn(fmt, ...)
  log(3, fmt, ...)
end
function M.error(fmt, ...)
  log(4, fmt, ...)
end

---@param n integer|nil maximum number of most recent entries
---@return string[]
function M.entries(n)
  if not n or n >= #entries then
    return vim.list_extend({}, entries)
  end
  return vim.list_slice(entries, #entries - n + 1, #entries)
end

function M.clear()
  entries = {}
end

return M
