---@mod plantview.health :checkhealth plantview

local M = {}

function M.check()
  local health = vim.health
  local config = require("plantview.config")
  local detect = require("plantview.compiler.detect")

  health.start("PlantView.nvim")
  if vim.fn.has("nvim-0.10") == 1 then
    health.ok("Neovim " .. tostring(vim.version()))
  else
    health.error("Neovim 0.10 or newer is required")
  end

  local cfg = config.get()
  detect.invalidate(cfg.compiler.executable)
  local info, err = detect.resolve(cfg.compiler.executable)
  if info then
    health.ok(("PlantUML executable: %s"):format(info.path))
    -- Synchronous wait is acceptable here: :checkhealth is an explicit,
    -- blocking diagnostic command.
    local version, verr
    local done = false
    detect.version(info, function(v, e)
      version, verr, done = v, e, true
    end, 30000)
    vim.wait(31000, function()
      return done
    end, 50)
    if version then
      health.ok("PlantUML version: " .. version)
    else
      health.error("`plantuml -version` failed", { verr or "timed out" })
    end
  else
    health.error(err and err.message or "PlantUML executable not found", {
      "Install PlantUML (e.g. `sudo apt install plantuml`)",
      "or set `compiler.executable` to its absolute path",
    })
  end

  if vim.fn.executable("java") == 1 then
    health.ok("java found: " .. vim.fn.exepath("java"))
  else
    health.warn("java not found in $PATH (PlantUML needs a Java runtime unless your launcher bundles one)")
  end

  if vim.fn.has("unix") == 1 and vim.fn.has("mac") == 0 then
    if vim.fn.executable("xdg-open") == 1 then
      health.ok("xdg-open found (used to open PDF/PNG/SVG artifacts)")
    elseif cfg.viewer.command == nil then
      health.warn("xdg-open not found; set `viewer.command` to open artifacts")
    end
  end
end

return M
