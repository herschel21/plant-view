---@mod plantview.viewer Artifact viewer integration
---
---   * txt / utxt: shown in a Neovim scratch buffer (`plantview.viewer.ascii`)
---   * pdf / png / svg: `viewer.command` if configured, otherwise the system
---     default application (`xdg-open` on Linux, `open` on macOS,
---     `vim.ui.open()` elsewhere).
---
--- External viewers are started detached so they outlive Neovim and never
--- block it.

local backend = require("plantview.compiler.backend")
local config = require("plantview.config")
local ascii = require("plantview.viewer.ascii")
local notify = require("plantview.utils.notify")
local logger = require("plantview.utils.logger")

local M = {}

---Default opener command for the current platform.
---@param file string
---@return string[]|nil
function M.default_command(file)
  if vim.fn.has("mac") == 1 then
    return { "open", file }
  end
  if vim.fn.has("unix") == 1 and vim.fn.executable("xdg-open") == 1 then
    return { "xdg-open", file }
  end
  return nil
end

---Build the argv for an external viewer, or nil when the command is a
---function or the platform default `vim.ui.open()` must be used.
---@param file string
---@param command nil|string|string[]|function
---@return string[]|nil
function M.build_command(file, command)
  if type(command) == "string" then
    return { command, file }
  elseif type(command) == "table" then
    local argv = vim.deepcopy(command)
    argv[#argv + 1] = file
    return argv
  end
  return M.default_command(file)
end

---Spawn an external viewer.
---@param argv string[]
---@return boolean ok
---@return string|nil err
local function spawn(argv)
  logger.debug("opening viewer: %s", table.concat(argv, " "))
  local ok, err = pcall(vim.system, argv, { detach = true, text = true }, function(res)
    if res.code ~= 0 then
      notify.error(
        ("viewer `%s` exited with code %d%s"):format(
          argv[1],
          res.code,
          (res.stderr and res.stderr ~= "") and (": " .. vim.trim(res.stderr)) or ""
        )
      )
    end
  end)
  if not ok then
    return false, ("cannot start viewer `%s`: %s"):format(argv[1], tostring(err))
  end
  return true
end

---Open an artifact.
---@param file string
---@param format string
---@return boolean ok
---@return string|nil err
function M.open(file, format)
  if not (vim.uv or vim.loop).fs_stat(file) then
    return false, ("artifact %s does not exist"):format(file)
  end
  local spec = backend.get(format)
  if spec and spec.text then
    return ascii.open(file)
  end

  local command = config.get().viewer.command
  if vim.is_callable(command) then
    local fn = command --[[@as fun(file: string, format: string)]]
    local ok, err = pcall(fn, file, format)
    if not ok then
      return false, ("viewer.command failed: %s"):format(tostring(err))
    end
    return true
  end

  local argv = M.build_command(file, command)
  if argv then
    return spawn(argv)
  end

  local _, err = vim.ui.open(file)
  if err then
    return false, err
  end
  return true
end

---Called after every successful compilation: refreshes open text previews.
---@param file string
---@param format string
function M.on_compiled(file, format)
  local spec = backend.get(format)
  if spec and spec.text then
    ascii.refresh(file)
  end
end

return M
