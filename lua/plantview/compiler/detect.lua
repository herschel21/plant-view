---@mod plantview.compiler.detect PlantUML executable detection
---
--- Resolves the configured executable to an absolute path and verifies that
--- it is executable. Results are cached per configured executable string and
--- invalidated by `setup()`, by `:PlantViewInfo` and whenever spawning the
--- executable fails. The version (`plantuml -version`, which starts a JVM and
--- takes about a second) is fetched asynchronously, only on demand, and cached.

local uv = vim.uv or vim.loop
local backend = require("plantview.compiler.backend")
local job = require("plantview.compiler.job")
local path = require("plantview.utils.path")
local logger = require("plantview.utils.logger")

local M = {}

---@class plantview.CompilerInfo
---@field executable string configured value
---@field path string absolute path
---@field realpath string path with symlinks resolved
---@field version string|nil e.g. "1.2020.02"
---@field version_output string|nil full `-version` output
---@field version_error string|nil

---@class plantview.DetectError
---@field kind "missing_executable"
---@field message string

---@type table<string, plantview.CompilerInfo>
local cache = {}

---@type table<plantview.CompilerInfo, fun(version: string|nil, err: string|nil)[]>
local version_waiters = {}

---Resolve and verify an executable. Cheap: no process is spawned.
---@param executable string
---@return plantview.CompilerInfo|nil info
---@return plantview.DetectError|nil err
function M.resolve(executable)
  local cached = cache[executable]
  if cached then
    return cached
  end

  local resolved
  if executable:find("/", 1, true) or executable:sub(1, 1) == "~" then
    resolved = path.absolute(executable)
  else
    resolved = vim.fn.exepath(executable)
    if resolved == "" then
      return nil,
        {
          kind = "missing_executable",
          message = ("PlantUML executable '%s' was not found in $PATH"):format(executable),
        }
    end
  end

  local st = uv.fs_stat(resolved)
  if not st then
    return nil, { kind = "missing_executable", message = ("PlantUML executable '%s' does not exist"):format(resolved) }
  end
  if st.type ~= "file" then
    return nil, { kind = "missing_executable", message = ("'%s' is not a regular file"):format(resolved) }
  end
  if not uv.fs_access(resolved, "X") then
    return nil, { kind = "missing_executable", message = ("'%s' is not executable"):format(resolved) }
  end

  local info = {
    executable = executable,
    path = resolved,
    realpath = uv.fs_realpath(resolved) or resolved,
  }
  cache[executable] = info
  logger.debug("resolved plantuml executable %q -> %s", executable, resolved)
  return info
end

---Drop cached detection results (all, or for one executable).
---@param executable string|nil
function M.invalidate(executable)
  if executable then
    cache[executable] = nil
  else
    cache = {}
  end
end

---Extract the version number from `plantuml -version` output.
---@param output string
---@return string|nil
function M.parse_version(output)
  return output:match("PlantUML version ([%w%.%-]+)") or output:match("[Vv]ersion%s+(%d[%w%.%-]*)")
end

---Fetch the compiler version asynchronously (cached on `info`).
---@param info plantview.CompilerInfo
---@param cb fun(version: string|nil, err: string|nil)
---@param timeout integer|nil
function M.version(info, cb, timeout)
  if info.version or info.version_error then
    vim.schedule(function()
      cb(info.version, info.version_error)
    end)
    return
  end
  local waiters = version_waiters[info]
  if waiters then
    waiters[#waiters + 1] = cb
    return
  end
  version_waiters[info] = { cb }
  job.run(backend.version_args(info.path), { timeout = timeout or 30000 }, function(res)
    local output = (res.stdout or "") .. (res.stderr or "")
    if res.reason == "exit" and res.code == 0 then
      info.version = M.parse_version(output) or "unknown"
      info.version_output = output
    else
      info.version_error = res.error
        or ("`%s -version` failed (%s, exit code %s): %s"):format(
          info.path,
          res.reason,
          tostring(res.code),
          vim.trim(output)
        )
      logger.warn("%s", info.version_error)
    end
    local list = version_waiters[info] or {}
    version_waiters[info] = nil
    for _, waiter in ipairs(list) do
      waiter(info.version, info.version_error)
    end
  end)
end

return M
