---@mod plantview.compiler.job Asynchronous process execution
---
--- Wraps `vim.system()` with:
---   * a timeout implemented with a `vim.uv` timer,
---   * cancellation with SIGTERM followed by SIGKILL after a grace period,
---   * process-group signalling, so wrapper scripts that do not `exec` the
---     JVM cannot leave orphaned children behind,
---   * a single, always-asynchronous completion callback that runs on the
---     main loop (never in a fast event context), even when spawning fails.
---
--- The module never builds shell strings: `cmd` is an argument vector.

local uv = vim.uv or vim.loop
local logger = require("plantview.utils.logger")

local M = {}

---Grace period between SIGTERM and SIGKILL.
M.kill_grace_ms = 2000

---@class plantview.JobResult
---@field reason "exit"|"cancelled"|"timeout"|"spawn_error"|string why the job ended
---@field code integer|nil exit code
---@field signal integer|nil terminating signal
---@field stdout string
---@field stderr string
---@field error string|nil spawn error message
---@field duration_ms number
---@field cmd string[]

---@class plantview.Job
---@field cmd string[]
---@field pid integer|nil
---@field done boolean
---@field reason string|nil
---@field _obj vim.SystemObj|nil
---@field _timeout uv.uv_timer_t|nil
---@field _killer uv.uv_timer_t|nil
local Job = {}
Job.__index = Job

local function close_timer(t)
  if t and not t:is_closing() then
    t:stop()
    t:close()
  end
end

---Send `sig` to the job's process group, falling back to the process itself.
---@param sig string
function Job:_signal(sig)
  if self.done or not self.pid then
    return
  end
  -- The process was started with `detach = true` (setsid), so its pid is
  -- also its process-group id.
  local ok = uv.kill(-self.pid, sig)
  if ok ~= 0 and self._obj then
    pcall(self._obj.kill, self._obj, sig)
  end
end

---Request termination. Safe to call from any context, any number of times.
---@param reason string|nil recorded as the result's `reason` (default "cancelled")
---@return boolean true when a running process was signalled
function Job:cancel(reason)
  if self.done then
    return false
  end
  if not self.reason then
    self.reason = reason or "cancelled"
  end
  logger.debug("job %s: %s, sending SIGTERM", tostring(self.pid), self.reason)
  self:_signal("sigterm")
  if not self._killer then
    self._killer = uv.new_timer()
    self._killer:start(M.kill_grace_ms, 0, function()
      close_timer(self._killer)
      if not self.done then
        logger.warn("job %s did not exit after SIGTERM, sending SIGKILL", tostring(self.pid))
        self:_signal("sigkill")
      end
    end)
  end
  return true
end

---@return boolean
function Job:is_running()
  return not self.done
end

---@class plantview.JobOpts
---@field cwd string|nil
---@field stdin string|nil data written to stdin (stdin is closed afterwards)
---@field timeout integer|nil milliseconds; nil or 0 disables the timeout

---Start a process.
---@param cmd string[]
---@param opts plantview.JobOpts
---@param on_exit fun(result: plantview.JobResult) called on the main loop
---@return plantview.Job
function M.run(cmd, opts, on_exit)
  local self = setmetatable({ cmd = cmd, done = false }, Job)
  local started = uv.hrtime()

  local function finish(result)
    self.done = true
    close_timer(self._timeout)
    close_timer(self._killer)
    result.duration_ms = (uv.hrtime() - started) / 1e6
    result.cmd = cmd
    vim.schedule(function()
      on_exit(result)
    end)
  end

  local ok, obj = pcall(vim.system, cmd, {
    cwd = opts.cwd,
    stdin = opts.stdin,
    text = false,
    detach = true,
  }, function(res)
    finish({
      reason = self.reason or "exit",
      code = res.code,
      signal = res.signal,
      stdout = res.stdout or "",
      stderr = res.stderr or "",
    })
  end)

  if not ok then
    logger.error("failed to spawn %s: %s", cmd[1], tostring(obj))
    finish({ reason = "spawn_error", error = tostring(obj), stdout = "", stderr = "" })
    return self
  end

  self._obj = obj
  self.pid = obj.pid
  logger.debug("job %d started: %s", self.pid, table.concat(cmd, " "))

  if opts.timeout and opts.timeout > 0 then
    self._timeout = uv.new_timer()
    self._timeout:start(opts.timeout, 0, function()
      close_timer(self._timeout)
      self:cancel("timeout")
    end)
  end

  return self
end

return M
