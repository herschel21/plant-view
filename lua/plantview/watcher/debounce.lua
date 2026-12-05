---@mod plantview.watcher.debounce Trailing-edge debouncer backed by a vim.uv timer
---
--- Every `trigger()` restarts the timer; the callback runs once, on the main
--- loop, `delay` milliseconds after the last trigger. A sequence number makes
--- sure a callback that was already queued by libuv does not run after a
--- later `cancel()` or `trigger()`.

local uv = vim.uv or vim.loop

---@class plantview.Debouncer
---@field private _fn fun()
---@field private _timer uv.uv_timer_t
---@field private _seq integer
---@field private _pending boolean
---@field private _closed boolean
local Debouncer = {}
Debouncer.__index = Debouncer

local M = {}

---@param fn fun() callback, executed on the main loop
---@return plantview.Debouncer
function M.new(fn)
  return setmetatable({
    _fn = fn,
    _timer = assert(uv.new_timer()),
    _seq = 0,
    _pending = false,
    _closed = false,
  }, Debouncer)
end

---(Re)start the timer.
---@param delay integer milliseconds
function Debouncer:trigger(delay)
  if self._closed then
    return
  end
  self._seq = self._seq + 1
  local seq = self._seq
  self._pending = true
  self._timer:stop()
  self._timer:start(delay, 0, function()
    vim.schedule(function()
      if self._closed or not self._pending or seq ~= self._seq then
        return
      end
      self._pending = false
      self._fn()
    end)
  end)
end

---Cancel a pending callback.
function Debouncer:cancel()
  if self._closed then
    return
  end
  self._seq = self._seq + 1
  self._pending = false
  self._timer:stop()
end

---@return boolean
function Debouncer:pending()
  return self._pending
end

---@return boolean
function Debouncer:is_closed()
  return self._closed
end

---Cancel and release the timer handle. The debouncer cannot be reused.
function Debouncer:close()
  if self._closed then
    return
  end
  self._closed = true
  self._pending = false
  if not self._timer:is_closing() then
    self._timer:stop()
    self._timer:close()
  end
end

return M
