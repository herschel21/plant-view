---@mod plantview PlantView.nvim public API
---
--- Thin facade over the internal modules. Heavy modules are loaded lazily,
--- so requiring `plantview` at startup is cheap.
---
--- Every action function returns `ok, message` and also reports problems
--- through `vim.notify`, so it can be bound to keymaps directly.

local M = {}

local function controller()
  return require("plantview.controller")
end

local function notify()
  return require("plantview.utils.notify")
end

---Configure PlantView. Raises an error describing every invalid option.
---Calling it is optional; the defaults are used otherwise.
---@param opts table|nil
function M.setup(opts)
  local cfg = require("plantview.config").setup(opts)
  require("plantview.utils.logger").set_file_logging(cfg.debug)
  require("plantview.compiler.detect").invalidate()
  M.bootstrap()
end

local bootstrapped = false

---Create commands and autocommands and attach to already open PlantUML
---buffers. Idempotent; called from `plugin/plantview.lua`.
function M.bootstrap()
  if not bootstrapped then
    bootstrapped = true
    require("plantview.commands").create()
    require("plantview.autocmds").create()
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "plantuml" then
      controller().attach(buf)
    end
  end
end

---@param ok boolean|nil
---@param msg string|nil
---@return boolean
---@return string|nil
local function report(ok, msg)
  if not ok and msg then
    notify().error(msg)
  end
  return ok == true, msg
end

---Compile a buffer.
---@param opts {bufnr: integer|nil, format: string|nil}|nil
---@return boolean ok
---@return string|nil err
function M.compile(opts)
  opts = opts or {}
  if opts.format ~= nil and not require("plantview.compiler.backend").is_valid(opts.format) then
    return report(
      false,
      ("invalid format '%s' (expected one of: %s)"):format(
        tostring(opts.format),
        table.concat(require("plantview.compiler.backend").order, ", ")
      )
    )
  end
  return report(controller().compile(opts.bufnr, { format = opts.format, reason = "manual" }))
end

---Open the generated artifact (compiling first when needed).
---@param opts {bufnr: integer|nil}|nil
---@return boolean ok
---@return string|nil msg
function M.open(opts)
  local ok, msg = controller().open((opts or {}).bufnr)
  if ok and msg then
    notify().info(msg)
  end
  return report(ok, msg)
end

---Stop the running / pending compilation.
---@param opts {bufnr: integer|nil}|nil
---@return boolean ok
---@return string|nil msg
function M.stop(opts)
  local bufnr = (opts or {}).bufnr
  if bufnr == nil or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local ok, msg = controller().stop(bufnr)
  if ok then
    notify().info(msg)
    return true, msg
  end
  if require("plantview.state").get(bufnr) then
    -- Attached, but nothing was running: not an error.
    notify().warn(msg)
    return false, msg
  end
  return report(false, msg)
end

---Toggle automatic compilation for a buffer.
---@param opts {bufnr: integer|nil}|nil
---@return boolean|nil enabled
---@return string|nil err
function M.toggle(opts)
  local enabled, err = controller().toggle((opts or {}).bufnr)
  if enabled == nil then
    report(false, err)
    return nil, err
  end
  notify().info("automatic compilation " .. (enabled and "enabled" or "disabled"))
  return enabled
end

---Remove generated files of a buffer (or of the whole project with `all`).
---@param opts {bufnr: integer|nil, all: boolean|nil}|nil
---@return string[]|nil removed
---@return string|nil err
function M.clean(opts)
  opts = opts or {}
  local removed, err = controller().clean(opts.bufnr, opts.all)
  if not removed then
    report(false, err)
    return nil, err
  end
  notify().info(("removed %d file%s"):format(#removed, #removed == 1 and "" or "s"))
  return removed
end

---Show compiler and buffer information.
---@param opts {bufnr: integer|nil}|nil
function M.info(opts)
  local bufnr = (opts or {}).bufnr or vim.api.nvim_get_current_buf()
  require("plantview.info").show(bufnr)
end

---Status of a buffer, or nil when PlantView is not attached.
---@param bufnr integer|nil
---@return plantview.StatusInfo|nil
function M.status(bufnr)
  if not package.loaded["plantview.controller"] then
    return nil
  end
  return controller().status(bufnr)
end

local LABELS = {
  idle = "idle",
  pending = "pending",
  compiling = "compiling",
  success = "ok",
  failed = "error",
  cancelled = "cancelled",
}

---Short statusline component, e.g. "PlantUML pdf ok". Empty string when
---PlantView is not attached to the buffer. A trailing `*` marks a stale
---artifact.
---@param bufnr integer|nil
---@return string
function M.statusline(bufnr)
  local s = M.status(bufnr)
  if not s then
    return ""
  end
  return ("PlantUML %s %s%s"):format(s.format, LABELS[s.status] or s.status, s.stale and "*" or "")
end

return M
