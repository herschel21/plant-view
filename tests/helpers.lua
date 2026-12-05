local uv = vim.uv or vim.loop

local M = {}

M.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
M.fake = M.root .. "/tests/fixtures/fake-plantuml"
M.has_plantuml = vim.fn.executable("plantuml") == 1

local tmpdirs = {}

---Create a fresh temporary directory (removed by M.cleanup()).
---@param name string|nil optional subdirectory name (may contain spaces)
function M.tmpdir(name)
  local base = uv.fs_mkdtemp((uv.os_tmpdir() or "/tmp") .. "/plantview-test-XXXXXX")
  tmpdirs[#tmpdirs + 1] = base
  if name then
    local dir = base .. "/" .. name
    vim.fn.mkdir(dir, "p")
    return dir, base
  end
  return base, base
end

function M.cleanup()
  for _, d in ipairs(tmpdirs) do
    require("plantview.utils.path").rm_rf(d)
  end
  tmpdirs = {}
end

function M.write(file, content)
  vim.fn.mkdir(vim.fn.fnamemodify(file, ":h"), "p")
  local fh = assert(io.open(file, "w"))
  fh:write(content)
  fh:close()
  return file
end

function M.read(file)
  local fh = io.open(file, "r")
  if not fh then
    return nil
  end
  local data = fh:read("*a")
  fh:close()
  return data
end

function M.exists(file)
  return uv.fs_stat(file) ~= nil
end

---Wait (processing events) until cond() is truthy. Fails the test on timeout.
function M.wait_for(cond, timeout, msg)
  local ok = vim.wait(timeout or 10000, cond, 10)
  assert(ok, "timed out waiting for: " .. (msg or "condition"))
end

M.diagram = "@startuml\nAlice -> Bob: hello\n@enduml\n"

---Open a file in a new buffer and return its number.
function M.edit(file)
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  return vim.api.nvim_get_current_buf()
end

---Reset PlantView between tests: detach every buffer, wipe buffers, reset config.
function M.reset(opts)
  local controller = package.loaded["plantview.controller"]
  if controller then
    controller.shutdown({ clean = false })
  end
  vim.cmd("silent! %bwipeout!")
  require("plantview.config").reset()
  require("plantview.compiler.detect").invalidate()
  if opts then
    require("plantview.config").setup(opts)
  end
end

---Replace buffer contents and fire TextChanged like an interactive edit would.
function M.set_lines(buf, text)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { trimempty = true }))
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
end

---Number of times the fake compiler was invoked (requires FAKE_LOG).
function M.invocations(log)
  local data = M.read(log)
  if not data or data == "" then
    return 0
  end
  return #vim.split(vim.trim(data), "\n")
end

---Capture vim.notify calls. Returns the list and a restore function.
function M.capture_notify()
  local messages = {}
  local orig = vim.notify
  vim.notify = function(msg, level)
    messages[#messages + 1] = { msg = msg, level = level }
  end
  return messages, function()
    vim.notify = orig
  end
end

---Wait until the buffer's PlantView status is one of `statuses`.
function M.wait_status(buf, statuses, timeout)
  if type(statuses) == "string" then
    statuses = { statuses }
  end
  M.wait_for(function()
    local s = require("plantview").status(buf)
    return s and vim.tbl_contains(statuses, s.status)
  end, timeout or 10000, "status " .. table.concat(statuses, "/"))
  return require("plantview").status(buf)
end

return M
