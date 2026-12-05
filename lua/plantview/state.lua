---@mod plantview.state Per-buffer state registry
---
--- Holds one record per attached PlantUML buffer. This module only stores
--- data; behaviour lives in `plantview.controller`.

local M = {}

---@enum plantview.Status
M.Status = {
  IDLE = "idle",
  PENDING = "pending",
  COMPILING = "compiling",
  SUCCESS = "success",
  FAILED = "failed",
  CANCELLED = "cancelled",
}

---@class plantview.Artifact
---@field path string primary artifact
---@field paths string[] every published file (multi-diagram sources)
---@field format string
---@field version integer buffer content version that was compiled
---@field generation integer
---@field time integer os.time() of publication

---@class plantview.BufferState
---@field bufnr integer
---@field status plantview.Status
---@field generation integer incremented for every compile request and stop
---@field version integer content version, incremented for every real edit
---@field format string active output format
---@field auto boolean automatic compilation enabled for this buffer
---@field handle plantview.CompileHandle|nil running compilation
---@field running {version: integer, format: string, reason: string, started: number}|nil
---@field debouncer plantview.Debouncer|nil
---@field artifact plantview.Artifact|nil last successfully published artifact
---@field last_success {version: integer, format: string}|nil
---@field last_result plantview.CompileResult|nil
---@field last_failure_key string|nil used to avoid repeating identical notifications
---@field loc_items table[] diagnostics items of the last failure
---@field deferred boolean compile postponed until InsertLeave
---@field writing boolean PlantView is writing the buffer itself
---@field open_after_compile boolean open the viewer after the next success
---@field viewer_opened boolean auto_open already happened
---@field last_seen_tick integer changedtick last seen by the change handler

---@type table<integer, plantview.BufferState>
local buffers = {}

---@param bufnr integer
---@param init {format: string, auto: boolean}
---@return plantview.BufferState
function M.create(bufnr, init)
  local st = {
    bufnr = bufnr,
    status = M.Status.IDLE,
    generation = 0,
    version = 0,
    format = init.format,
    auto = init.auto,
    handle = nil,
    running = nil,
    debouncer = nil,
    artifact = nil,
    last_success = nil,
    last_result = nil,
    last_failure_key = nil,
    loc_items = {},
    deferred = false,
    writing = false,
    open_after_compile = false,
    viewer_opened = false,
    last_seen_tick = 0,
  }
  buffers[bufnr] = st
  return st
end

---@param bufnr integer
---@return plantview.BufferState|nil
function M.get(bufnr)
  return buffers[bufnr]
end

---@param bufnr integer
function M.remove(bufnr)
  buffers[bufnr] = nil
end

---@return plantview.BufferState[]
function M.all()
  local list = {}
  for _, st in pairs(buffers) do
    list[#list + 1] = st
  end
  return list
end

return M
