---@mod plantview.compiler Compilation engine
---
--- Compiles one source file into one output format. Completely independent
--- of buffers, windows and user interaction: callers pass a plain request and
--- receive a plain result object.
---
--- Two input modes are supported:
---   * file mode: PlantUML reads the file from disk (`plantuml -tFMT -o DIR file`)
---   * pipe mode: the caller provides the contents, which are written to
---     PlantUML's stdin (`plantuml -tFMT -pipe`). The working directory is the
---     source file's directory, so relative `!include`s resolve exactly as in
---     file mode.
---
--- Output is staged in a private temporary directory and published
--- atomically only when the run succeeded *and* `request.is_current()` still
--- returns true at publication time (stale-result protection).

local backend = require("plantview.compiler.backend")
local config = require("plantview.config")
local detect = require("plantview.compiler.detect")
local job = require("plantview.compiler.job")
local output = require("plantview.compiler.output")
local path = require("plantview.utils.path")
local logger = require("plantview.utils.logger")

local M = {}

---@alias plantview.ErrorKind
---| "compile_error"      PlantUML rejected the diagram
---| "missing_executable" plantuml is not installed / not executable
---| "missing_dependency" plantuml started but a dependency (Java) is missing
---| "timeout"            the job exceeded `compile.timeout`
---| "cancelled"          the job was stopped or superseded
---| "crash"              the compiler crashed (exception, killed by a signal)
---| "io_error"           output directory / publication failure
---| "no_output"          PlantUML succeeded but produced nothing
---| "write_error"        the buffer could not be written (set by the controller)
---| "no_file"            the buffer has no file name (set by the controller)

---@class plantview.CompileRequest
---@field source string absolute path of the source file
---@field content string|nil buffer contents; selects pipe mode when set
---@field format string
---@field is_current (fun(): boolean)|nil publication guard

---@class plantview.CompileResult
---@field status "success"|"failed"|"cancelled"|"stale"
---@field kind plantview.ErrorKind|nil
---@field message string|nil human readable summary of a failure
---@field format string
---@field source string
---@field mode "file"|"pipe"
---@field reason string|nil job termination reason
---@field code integer|nil
---@field signal integer|nil
---@field stdout string
---@field stderr string
---@field duration_ms number|nil
---@field cmd string[]|nil
---@field artifact string|nil primary published artifact
---@field artifacts string[]|nil all published artifacts
---@field render_stderr string|nil original stderr when a syntax pass replaced it

---@class plantview.CompileHandle
---@field cancel fun(reason: string|nil): boolean
---@field done boolean
---@field argv string[]|nil
---@field tmpdir string|nil
---@field job plantview.Job|nil
---@field cleanup_now fun() synchronous cleanup used during shutdown

local DEPENDENCY_PATTERNS = {
  "Cannot find JVM",
  "java: not found",
  "java: command not found",
  "Unable to access jarfile",
  "JAVA_HOME is not defined",
  "no java runtime",
}

local CRASH_PATTERNS = {
  "Exception in thread",
  "java%.lang%.%w*Error",
  "java%.lang%.%w*Exception",
  "A fatal error has been detected by the Java Runtime",
}

---First non-empty, non-noise line of compiler output.
---@param text string
---@return string|nil
local function first_line(text)
  for line in text:gmatch("[^\r\n]+") do
    local trimmed = vim.trim(line)
    if trimmed ~= "" and not trimmed:match("^protocolVersion=") and not trimmed:match("^status=") then
      return trimmed
    end
  end
  return nil
end

---Classify a finished job. Does not touch the filesystem.
---@param res plantview.JobResult
---@param base plantview.CompileResult
---@param timeout integer
---@return plantview.CompileResult
function M.interpret(res, base, timeout)
  local r = base
  r.reason, r.code, r.signal = res.reason, res.code, res.signal
  r.stdout, r.stderr = res.stdout or "", res.stderr or ""
  r.duration_ms, r.cmd = res.duration_ms, res.cmd
  -- In pipe mode stdout carries the (binary) diagram, never diagnostics.
  local text = r.stderr .. (r.mode == "file" and ("\n" .. r.stdout) or "")

  if res.reason == "spawn_error" then
    r.status, r.kind = "failed", "missing_executable"
    r.message = ("could not start PlantUML: %s"):format(res.error or "unknown error")
  elseif res.reason == "timeout" then
    r.status, r.kind = "failed", "timeout"
    r.message = ("compilation timed out after %gs"):format(timeout / 1000)
  elseif res.reason ~= "exit" then
    r.status, r.kind = "cancelled", "cancelled"
    r.message = ("compilation cancelled (%s)"):format(res.reason)
  elseif res.code == 0 then
    r.status = "success"
  else
    r.status = "failed"
    local matched_dep, matched_crash = false, false
    for _, pat in ipairs(DEPENDENCY_PATTERNS) do
      if text:find(pat, 1, true) then
        matched_dep = true
        break
      end
    end
    for _, pat in ipairs(CRASH_PATTERNS) do
      if text:find(pat) then
        matched_crash = true
        break
      end
    end
    if res.code == 126 or res.code == 127 or matched_dep then
      r.kind = "missing_dependency"
      r.message = ("PlantUML could not run: %s"):format(first_line(text) or ("exit code " .. res.code))
    elseif matched_crash or (res.signal and res.signal ~= 0) then
      r.kind = "crash"
      r.message = ("PlantUML crashed: %s"):format(
        first_line(text) or ("signal " .. tostring(res.signal) .. ", exit code " .. tostring(res.code))
      )
    else
      r.kind = "compile_error"
      r.message = first_line(r.stderr) or ("PlantUML exited with code %d"):format(res.code)
    end
  end
  return r
end

---True when PlantUML failed while exporting its own error diagram. This
---happens for PDF output (PlantUML 1.2020: "UnsupportedOperationException:
---PDF" thrown from PSystemError) and leaves no location information.
---@param result plantview.CompileResult
---@return boolean
function M.error_report_crashed(result)
  return result.status == "failed" and result.kind == "crash" and result.stderr:find("PSystemError", 1, true) ~= nil
end

---Read a file synchronously (small diagram sources only).
---@param file string
---@return string|nil
local function read_file(file)
  local fh = io.open(file, "rb")
  if not fh then
    return nil
  end
  local data = fh:read("*a")
  fh:close()
  return data
end

---Compile `request` asynchronously. `on_done` is always called exactly once,
---on the main loop, after any temporary files have been removed.
---@param request plantview.CompileRequest
---@param on_done fun(result: plantview.CompileResult)
---@return plantview.CompileHandle
function M.compile(request, on_done)
  local cfg = config.get()
  local format = request.format
  assert(backend.is_valid(format), "invalid format: " .. tostring(format))

  -- `cancel` and `cleanup_now` are attached below, before the handle escapes.
  ---@diagnostic disable-next-line: missing-fields
  local handle = { done = false } ---@type plantview.CompileHandle
  ---@type plantview.CompileResult
  local result = {
    status = "failed",
    format = format,
    source = request.source,
    mode = request.content ~= nil and "pipe" or "file",
    stdout = "",
    stderr = "",
  }

  local function finish()
    if handle.done then
      return
    end
    handle.done = true
    if handle.tmpdir then
      output.cleanup_tmp(handle.tmpdir)
      handle.tmpdir = nil
    end
    logger.debug(
      "compile %s [%s] -> %s%s",
      request.source,
      format,
      result.status,
      result.kind and (" (" .. result.kind .. ")") or ""
    )
    on_done(result)
  end

  local function fail_async(kind, message)
    result.status, result.kind, result.message = "failed", kind, message
    vim.schedule(finish)
  end

  handle.cancel = function(reason)
    if handle.job then
      return handle.job:cancel(reason)
    end
    return false
  end

  handle.cleanup_now = function()
    if handle.job then
      handle.job:cancel("shutdown")
    end
    if handle.tmpdir then
      output.cleanup_tmp(handle.tmpdir)
      handle.tmpdir = nil
    end
  end

  local info, derr = detect.resolve(cfg.compiler.executable)
  if not info then
    fail_async("missing_executable", derr and derr.message or "PlantUML executable not found")
    return handle
  end

  local cwd = path.dirname(request.source)
  if not path.is_dir(cwd) then
    fail_async("io_error", ("source directory %s does not exist"):format(cwd))
    return handle
  end

  local paths = output.paths(request.source, cfg.output)
  local tmpdir, perr = output.prepare(paths)
  if not tmpdir then
    fail_async("io_error", perr)
    return handle
  end
  handle.tmpdir = tmpdir

  local pipe = request.content ~= nil
  handle.argv = backend.build_args({
    executable = info.path,
    args = cfg.compiler.args,
    format = format,
    source = request.source,
    output_dir = tmpdir,
    pipe = pipe,
    filename = pipe and path.basename(request.source) or nil,
  })

  local timeout = cfg.compile.timeout

  ---Second pass: recover error locations with `-syntax` (see
  ---`error_report_crashed`). Replaces stderr with the syntax report.
  local function syntax_pass()
    local content = request.content or read_file(request.source)
    if not content then
      return finish()
    end
    local argv = backend.syntax_args(info.path, cfg.compiler.args)
    handle.job = job.run(argv, { cwd = cwd, stdin = content, timeout = timeout }, function(res)
      if res.reason == "exit" and res.code ~= 0 and (res.stdout or ""):find("ERROR", 1, true) then
        result.render_stderr = result.stderr
        result.stderr = res.stdout .. (res.stderr or "")
        result.kind = "compile_error"
        result.message = nil
        local lines = vim.split(res.stdout, "\n")
        for i, line in ipairs(lines) do
          if vim.trim(line) == "ERROR" and lines[i + 2] then
            result.message = ("line %s: %s"):format(tonumber(lines[i + 1]) and tonumber(lines[i + 1]) + 1 or "?", vim.trim(lines[i + 2]))
            break
          end
        end
        result.message = result.message or "syntax error"
      elseif res.reason ~= "exit" and res.reason ~= "spawn_error" then
        -- Stopped or timed out during the second pass.
        M.interpret(res, result, timeout)
      end
      finish()
    end)
  end

  handle.job = job.run(handle.argv, { cwd = cwd, stdin = request.content, timeout = timeout }, function(res)
    M.interpret(res, result, timeout)

    if M.error_report_crashed(result) then
      return syntax_pass()
    end

    if result.kind == "missing_executable" or result.kind == "missing_dependency" then
      detect.invalidate(cfg.compiler.executable)
    end

    if result.status == "success" and handle.tmpdir then
      local spec = assert(backend.get(format))
      if pipe then
        if result.stdout == "" then
          result.status, result.kind = "failed", "no_output"
          result.message = "PlantUML produced no output"
          return finish()
        end
        local staged = ("%s/%s.%s"):format(handle.tmpdir, paths.stem, spec.produced[1])
        local ok, werr = output.write_file(staged, result.stdout)
        if not ok then
          result.status, result.kind = "failed", "io_error"
          result.message = ("cannot write %s: %s"):format(staged, tostring(werr))
          return finish()
        end
      end

      local staged = output.collect(handle.tmpdir, format)
      if #staged == 0 then
        result.status, result.kind = "failed", "no_output"
        result.message = "PlantUML produced no output (does the file contain @startuml ... @enduml?)"
        return finish()
      end

      if request.is_current and not request.is_current() then
        result.status = "stale"
        return finish()
      end

      local published, err = output.publish(staged, paths, format)
      if not published then
        result.status, result.kind, result.message = "failed", "io_error", err
        return finish()
      end
      result.artifact = published[1]
      result.artifacts = published
    end
    finish()
  end)

  return handle
end

---Output locations for a source using the current configuration.
---@param source string
---@return plantview.OutputPaths
function M.paths(source)
  return output.paths(source, config.get().output)
end

return M
