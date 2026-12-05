---@mod plantview.controller Buffer lifecycle and compilation scheduling
---
--- The controller owns the per-buffer workflow:
---
---   attach -> edits -> debounce -> (write) -> compile -> publish -> status
---
--- It connects the watcher (change detection), the compiler (execution), the
--- diagnostics subsystem and the viewer, and it is the only module that
--- mutates `plantview.state`.
---
--- Generation tracking: every compile request and every stop increments the
--- buffer's `generation`. A compilation captures the generation it was
--- started with; its result is published (artifact moved into place, status
--- and diagnostics updated) only while that generation is still current.
---
--- Content versions: `b:changedtick` also increments when a buffer is
--- written, so it cannot tell "edited" from "saved". The controller keeps its
--- own `version`, bumped only for real edits, and absorbs write-induced tick
--- changes in BufWritePost.

local uv = vim.uv or vim.loop
local compiler = require("plantview.compiler")
local config = require("plantview.config")
local diagnostics = require("plantview.diagnostics")
local output = require("plantview.compiler.output")
local state = require("plantview.state")
local viewer = require("plantview.viewer")
local watcher = require("plantview.watcher")
local debounce = require("plantview.watcher.debounce")
local path = require("plantview.utils.path")
local notify = require("plantview.utils.notify")
local logger = require("plantview.utils.logger")

local Status = state.Status

local M = {}

---Files published during this session: path -> project output dir.
---Used by `output.clean_on_exit`.
---@type table<string, string>
local published = {}

-- Helpers ----------------------------------------------------------------------

---@param bufnr integer|nil
---@return integer
local function resolve_buf(bufnr)
  if bufnr == nil or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

---@param bufnr integer
---@return string|nil
local function source_path(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return nil
  end
  return path.absolute(name)
end

---@param bufnr integer
---@return integer
local function changedtick(bufnr)
  return vim.api.nvim_buf_get_changedtick(bufnr)
end

---@param bufnr integer
---@return boolean
local function in_insert_mode(bufnr)
  if vim.api.nvim_get_current_buf() ~= bufnr then
    return false
  end
  local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
  return mode == "i" or mode == "R"
end

---@param st plantview.BufferState
---@param pattern string
---@param extra table|nil
local function fire(st, pattern, extra)
  local data = vim.tbl_extend("force", M.status(st.bufnr) or { bufnr = st.bufnr }, extra or {})
  local ok, err = pcall(vim.api.nvim_exec_autocmds, "User", { pattern = pattern, modeline = false, data = data })
  if not ok then
    logger.error("User %s autocommand failed: %s", pattern, tostring(err))
  end
end

---@param st plantview.BufferState
---@param status plantview.Status
local function set_status(st, status)
  if st.status == status then
    return
  end
  st.status = status
  fire(st, "PlantViewStatus")
end

---Status to fall back to when nothing is pending or running.
---@param st plantview.BufferState
---@return plantview.Status
local function settled_status(st)
  local r = st.last_result
  if not r then
    return Status.IDLE
  elseif r.status == "success" then
    return Status.SUCCESS
  elseif r.status == "cancelled" then
    return Status.CANCELLED
  end
  return Status.FAILED
end

---Invalidate any running compilation of `st`.
---@param st plantview.BufferState
---@param reason string
---@return boolean cancelled true when a job was running
local function cancel_running(st, reason)
  st.generation = st.generation + 1
  if st.handle then
    st.handle.cancel(reason)
    st.handle = nil
    st.running = nil
    return true
  end
  return false
end

---Write the buffer to disk with Neovim's own writer (honours 'fileformat',
---'fileencoding', BufWrite* autocommands, ...).
---@param st plantview.BufferState
---@return boolean ok
---@return string|nil err
local function write_buffer(st)
  local bufnr = st.bufnr
  if vim.bo[bufnr].readonly then
    return false, "buffer is read-only"
  end
  st.writing = true
  local ok, err = pcall(vim.api.nvim_buf_call, bufnr, function()
    vim.cmd("silent lockmarks keepalt write")
  end)
  st.writing = false
  if not ok then
    return false, (tostring(err):gsub("^Vim%(%w+%):", ""))
  end
  if vim.bo[bufnr].modified then
    return false, "buffer is still modified after writing"
  end
  return true
end

-- Notifications -----------------------------------------------------------------

---@param result plantview.CompileResult
---@param items plantview.DiagnosticItem[]|nil
---@return string
local function failure_message(result, items)
  local name = vim.fs.basename(result.source or "")
  if result.kind == "compile_error" and items and #items > 0 then
    local first = items[1]
    local where = first.lnum and ("line %d: "):format(first.lnum) or ""
    if first.filename then
      where = vim.fs.basename(first.filename) .. ":" .. where
    end
    local more = #items > 1 and (" (+%d more)"):format(#items - 1) or ""
    return ("%s: %s%s%s — see :lopen"):format(name, where, first.text, more)
  end
  local labels = {
    missing_executable = "PlantUML not available",
    missing_dependency = "missing dependency",
    timeout = "timeout",
    crash = "compiler crashed",
    io_error = "output error",
    no_output = "no output",
    write_error = "cannot save buffer",
    no_file = "no file name",
  }
  return ("%s: %s: %s"):format(name ~= "" and name or "[No Name]", labels[result.kind] or "failed", result.message or "")
end

-- Result handling ---------------------------------------------------------------

---@param st plantview.BufferState
---@param result plantview.CompileResult
---@param reason string
local function handle_failure(st, result, reason)
  st.last_result = result
  st.open_after_compile = false
  local items = nil
  if result.kind == "compile_error" then
    items = diagnostics.items_from_result(result)
    st.loc_items = items
    diagnostics.publish(st.bufnr, items)
  end
  set_status(st, Status.FAILED)

  local key = ("%s:%s"):format(result.kind, items and items[1] and (tostring(items[1].lnum) .. items[1].text) or result.message)
  if config.get().diagnostics.notify and (reason == "manual" or key ~= st.last_failure_key) then
    notify.error(failure_message(result, items))
  end
  st.last_failure_key = key
  fire(st, "PlantViewCompileFailed", { kind = result.kind, message = result.message })
end

---@param st plantview.BufferState
---@param file string
---@param format string
local function open_viewer(st, file, format)
  st.viewer_opened = true
  local ok, err = viewer.open(file, format)
  if not ok then
    notify.error(err or "cannot open viewer")
  end
end

---@param st plantview.BufferState
---@param gen integer
---@param version integer
---@param reason string
---@param result plantview.CompileResult
local function on_result(st, gen, version, reason, result)
  -- Stale: the buffer was detached or a newer request/stop happened.
  if state.get(st.bufnr) ~= st or st.generation ~= gen then
    logger.debug("discarding stale result (generation %d, current %d)", gen, st.generation)
    return
  end
  st.handle = nil
  st.running = nil
  local cfg = config.get()

  if result.status == "success" then
    st.last_result = result
    st.artifact = {
      path = result.artifact,
      paths = result.artifacts,
      format = result.format,
      version = version,
      generation = gen,
      time = os.time(),
    }
    st.last_success = { version = version, format = result.format }
    local project_dir = compiler.paths(result.source).project_dir
    for _, file in ipairs(result.artifacts) do
      published[file] = project_dir
    end
    st.loc_items = {}
    st.last_failure_key = nil
    diagnostics.clear(st.bufnr)
    set_status(st, Status.SUCCESS)
    if reason == "manual" or cfg.compile.notify_success then
      notify.info(("compiled %s (%.1fs)"):format(vim.fs.basename(result.artifact), (result.duration_ms or 0) / 1000))
    end
    viewer.on_compiled(result.artifact, result.format)
    if st.open_after_compile or (cfg.viewer.auto_open and not st.viewer_opened) then
      st.open_after_compile = false
      open_viewer(st, result.artifact, result.format)
    end
    fire(st, "PlantViewCompileSucceeded")
  elseif result.status == "cancelled" or result.status == "stale" then
    -- Only reachable when the job was killed externally without a new
    -- generation (e.g. during shutdown).
    st.last_result = result
    set_status(st, Status.CANCELLED)
    fire(st, "PlantViewCompileCancelled")
  else
    handle_failure(st, result, reason)
  end
end

---Report a failure that happened before the compiler was started.
---@param st plantview.BufferState
---@param kind plantview.ErrorKind
---@param message string
---@param reason string
---@return boolean ok
---@return string err
local function fail_early(st, kind, message, reason)
  cancel_running(st, "superseded")
  handle_failure(st, {
    status = "failed",
    kind = kind,
    message = message,
    format = st.format,
    source = source_path(st.bufnr) or "",
    mode = "file",
    stdout = "",
    stderr = "",
  }, reason)
  return false, message
end

-- Public API ----------------------------------------------------------------------

---Attach PlantView to a buffer (idempotent).
---@param bufnr integer|nil
---@return plantview.BufferState|nil
function M.attach(bufnr)
  bufnr = resolve_buf(bufnr)
  local existing = state.get(bufnr)
  if existing then
    return existing
  end
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "plantuml" or vim.bo[bufnr].buftype ~= "" then
    return nil
  end
  local cfg = config.get()
  local st = state.create(bufnr, { format = cfg.compile.format, auto = cfg.auto_compile })
  st.last_seen_tick = changedtick(bufnr)
  st.debouncer = debounce.new(function()
    if state.get(bufnr) == st then
      M.compile(bufnr, { reason = "change" })
    end
  end)
  watcher.attach(bufnr, {
    on_change = M._on_change,
    on_save = M._on_save,
    on_insert_leave = M._on_insert_leave,
    on_win_enter = M._on_win_enter,
  })
  logger.debug("attached buffer %d (%s)", bufnr, vim.api.nvim_buf_get_name(bufnr))
  fire(st, "PlantViewAttach")
  return st
end

---Detach PlantView from a buffer, releasing its timer, job and autocommands.
---@param bufnr integer|nil
---@return boolean detached
function M.detach(bufnr)
  bufnr = resolve_buf(bufnr)
  local st = state.get(bufnr)
  if not st then
    return false
  end
  state.remove(bufnr)
  st.debouncer:close()
  cancel_running(st, "detached")
  watcher.detach(bufnr)
  diagnostics.clear(bufnr)
  logger.debug("detached buffer %d", bufnr)
  return true
end

---Get the state of an attached buffer, attaching PlantUML buffers on demand.
---@param bufnr integer|nil
---@return plantview.BufferState|nil
---@return string|nil err
function M.ensure(bufnr)
  bufnr = resolve_buf(bufnr)
  local st = state.get(bufnr) or M.attach(bufnr)
  if st then
    return st
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "invalid buffer"
  end
  local ft = vim.bo[bufnr].filetype
  if ft == "plantuml" then
    return nil, "this buffer cannot be compiled (special 'buftype')"
  end
  return nil, ("not a PlantUML buffer (filetype is '%s')"):format(ft == "" and "none" or ft)
end

---@class plantview.CompileOpts
---@field format string|nil switch the buffer's output format
---@field reason "manual"|"change"|"save"|"toggle"|nil default "manual"

---Compile a buffer.
---@param bufnr integer|nil
---@param opts plantview.CompileOpts|nil
---@return boolean started
---@return string|nil err
function M.compile(bufnr, opts)
  opts = opts or {}
  bufnr = resolve_buf(bufnr)
  local st, err = M.ensure(bufnr)
  if not st then
    return false, err
  end
  local cfg = config.get()
  local reason = opts.reason or "manual"

  st.debouncer:cancel()
  st.deferred = false
  if opts.format then
    st.format = opts.format
  end
  local format = st.format

  local source = source_path(bufnr)
  if not source then
    return fail_early(st, "no_file", "the buffer has no file name; save it first", reason)
  end

  local content = nil
  local on_disk = path.exists(source)
  if vim.bo[bufnr].modified or not on_disk then
    if cfg.compile.save_before_compile then
      if reason == "change" and in_insert_mode(bufnr) then
        -- Never write the file in the middle of typing; compile on InsertLeave.
        st.deferred = true
        set_status(st, Status.PENDING)
        return true
      end
      local ok, werr = write_buffer(st)
      if not ok then
        return fail_early(st, "write_error", werr or "unknown error", reason)
      end
    else
      content = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"
    end
  end

  local version = st.version
  if st.handle and st.running and st.running.version == version and st.running.format == format and reason ~= "manual" then
    logger.debug("buffer %d: identical compilation already running", bufnr)
    return true
  end
  if
    reason == "toggle"
    and not st.handle
    and st.last_success
    and st.last_success.version == version
    and st.last_success.format == format
    and st.artifact
    and path.exists(st.artifact.path)
  then
    set_status(st, Status.SUCCESS)
    return true
  end

  cancel_running(st, "superseded")
  local gen = st.generation
  st.running = { version = version, format = format, reason = reason, started = uv.hrtime() }
  set_status(st, Status.COMPILING)
  fire(st, "PlantViewCompileStarted", { reason = reason })
  logger.debug("buffer %d: compile generation %d (%s, %s)", bufnr, gen, format, reason)

  st.handle = compiler.compile({
    source = source,
    content = content,
    format = format,
    is_current = function()
      return state.get(bufnr) == st and st.generation == gen
    end,
  }, function(result)
    on_result(st, gen, version, reason, result)
  end)
  return true
end

---Stop the running compilation and any pending automatic compilation.
---@param bufnr integer|nil
---@return boolean stopped
---@return string message
function M.stop(bufnr)
  local st, err = M.ensure(bufnr)
  if not st then
    return false, err or "not a PlantView buffer"
  end
  local had_pending = st.debouncer:pending() or st.deferred
  st.debouncer:cancel()
  st.deferred = false
  st.open_after_compile = false
  if cancel_running(st, "cancelled") then
    set_status(st, Status.CANCELLED)
    fire(st, "PlantViewCompileCancelled")
    return true, "compilation stopped"
  end
  if had_pending then
    set_status(st, Status.CANCELLED)
    return true, "pending compilation cancelled"
  end
  return false, "no compilation is running"
end

---Toggle automatic compilation for a buffer. Enabling it compiles immediately
---when the artifact is missing or out of date.
---@param bufnr integer|nil
---@return boolean|nil enabled new state (nil on error)
---@return string|nil err
function M.toggle(bufnr)
  local st, err = M.ensure(bufnr)
  if not st then
    return nil, err
  end
  st.auto = not st.auto
  if st.auto then
    M.compile(st.bufnr, { reason = "toggle" })
  else
    st.debouncer:cancel()
    st.deferred = false
    if st.status == Status.PENDING then
      set_status(st, settled_status(st))
    end
  end
  return st.auto
end

---Open the artifact of the buffer's current format, compiling first when it
---does not exist yet.
---@param bufnr integer|nil
---@return boolean ok
---@return string|nil message error, or an informational message
function M.open(bufnr)
  local st, err = M.ensure(bufnr)
  if not st then
    return false, err
  end
  local format = st.format
  local file = st.artifact and st.artifact.format == format and st.artifact.path or nil
  if not file then
    local source = source_path(st.bufnr)
    if source then
      local candidate = output.artifact_path(compiler.paths(source), format)
      if path.exists(candidate) then
        file = candidate
      end
    end
  end
  if file and path.exists(file) then
    st.viewer_opened = true
    return viewer.open(file, format)
  end
  st.open_after_compile = true
  local ok, cerr = M.compile(st.bufnr, { reason = "manual" })
  if not ok then
    st.open_after_compile = false
    return false, cerr
  end
  return true, "compiling; the viewer opens when compilation succeeds"
end

---Remove generated files.
---@param bufnr integer|nil
---@param all boolean|nil clean the whole project output directory
---@return string[]|nil removed
---@return string|nil err
function M.clean(bufnr, all)
  local st, err = M.ensure(bufnr)
  if not st then
    return nil, err
  end
  local source = source_path(st.bufnr)
  if not source then
    return nil, "the buffer has no file name"
  end
  st.debouncer:cancel()
  st.deferred = false
  cancel_running(st, "cancelled")
  local paths = compiler.paths(source)
  local removed, cerr
  if all then
    removed, cerr = output.clean_all(paths)
  else
    removed = output.clean_source(paths)
  end
  if not removed then
    return nil, cerr
  end
  for _, file in ipairs(removed) do
    published[file] = nil
  end
  for _, other in ipairs(state.all()) do
    if other.artifact and not path.exists(other.artifact.path) then
      other.artifact = nil
      other.last_success = nil
      other.last_result = nil
      set_status(other, Status.IDLE)
    end
  end
  st.artifact, st.last_success, st.last_result = nil, nil, nil
  set_status(st, Status.IDLE)
  return removed
end

---Is the current artifact out of date with respect to the buffer?
---@param st plantview.BufferState
---@return boolean
local function is_stale(st)
  if not st.artifact then
    return false
  end
  if st.artifact.version ~= st.version or st.artifact.format ~= st.format then
    return true
  end
  return st.last_result ~= nil and st.last_result.status ~= "success"
end

---@class plantview.StatusInfo
---@field bufnr integer
---@field status plantview.Status
---@field format string
---@field auto boolean
---@field generation integer
---@field artifact string|nil
---@field artifacts string[]|nil
---@field stale boolean
---@field error_kind plantview.ErrorKind|nil
---@field message string|nil
---@field duration_ms number|nil

---Programmatic status of a buffer (nil when PlantView is not attached).
---@param bufnr integer|nil
---@return plantview.StatusInfo|nil
function M.status(bufnr)
  bufnr = resolve_buf(bufnr)
  local st = state.get(bufnr)
  if not st then
    return nil
  end
  local r = st.last_result
  local failed = r ~= nil and r.status == "failed"
  return {
    bufnr = bufnr,
    status = st.status,
    format = st.format,
    auto = st.auto,
    generation = st.generation,
    artifact = st.artifact and st.artifact.path or nil,
    artifacts = st.artifact and st.artifact.paths or nil,
    stale = is_stale(st),
    error_kind = (r and failed) and r.kind or nil,
    message = (r and failed) and r.message or nil,
    duration_ms = r and r.duration_ms or nil,
  }
end

-- Event handlers (called by the watcher / global autocommands) --------------------

---@param bufnr integer
function M._on_change(bufnr)
  local st = state.get(bufnr)
  if not st then
    return
  end
  local tick = changedtick(bufnr)
  if tick == st.last_seen_tick then
    return
  end
  st.last_seen_tick = tick
  st.version = st.version + 1
  local cfg = config.get()
  if st.auto and cfg.compile.on_change then
    st.debouncer:trigger(cfg.compile.debounce)
    set_status(st, Status.PENDING)
  end
end

---@param bufnr integer
function M._on_save(bufnr)
  local st = state.get(bufnr)
  if not st then
    return
  end
  -- Writing bumps b:changedtick; that is not an edit.
  st.last_seen_tick = changedtick(bufnr)
  if st.writing then
    return
  end
  if st.auto and config.get().compile.on_save then
    M.compile(bufnr, { reason = "save" })
  end
end

---@param bufnr integer
function M._on_insert_leave(bufnr)
  local st = state.get(bufnr)
  if st and st.deferred then
    st.deferred = false
    M.compile(bufnr, { reason = "change" })
  end
end

---@param bufnr integer
function M._on_win_enter(bufnr)
  local st = state.get(bufnr)
  if st and #st.loc_items > 0 then
    diagnostics.set_loclist(bufnr, st.loc_items)
  end
end

---The buffer was renamed (`:saveas`, `:file`): output paths changed.
---@param bufnr integer
function M.on_rename(bufnr)
  local st = state.get(bufnr)
  if not st then
    return
  end
  st.debouncer:cancel()
  st.deferred = false
  cancel_running(st, "cancelled")
  st.artifact, st.last_success, st.last_result = nil, nil, nil
  st.viewer_opened = false
  diagnostics.clear(bufnr)
  set_status(st, Status.IDLE)
end

---Release every resource. Called on VimLeavePre.
---@param opts {clean: boolean|nil}|nil `clean = false` skips clean_on_exit
function M.shutdown(opts)
  opts = opts or {}
  for _, st in ipairs(state.all()) do
    state.remove(st.bufnr)
    st.debouncer:close()
    st.generation = st.generation + 1
    if st.handle then
      st.handle.cleanup_now()
      st.handle = nil
    end
    watcher.detach(st.bufnr)
  end
  if opts.clean ~= false and config.get().output.clean_on_exit then
    for file, project_dir in pairs(published) do
      output.remove_files({ file }, project_dir)
    end
  end
  published = {}
end

---@return table<string, string>
function M._published()
  return published
end

return M
