---@mod plantview.autocmds Global autocommands (buffer lifecycle)
---
--- Attaches PlantView to PlantUML buffers and releases every per-buffer
--- resource (timer, job, autocommands, diagnostics) when a buffer goes away
--- or stops being a PlantUML buffer. Per-buffer change tracking lives in
--- `plantview.watcher`.

local M = {}

function M.create()
  local group = vim.api.nvim_create_augroup("plantview", { clear = true })
  local function controller()
    return require("plantview.controller")
  end
  local function attached(buf)
    return package.loaded["plantview.state"] ~= nil and require("plantview.state").get(buf) ~= nil
  end

  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    desc = "PlantView: attach to PlantUML buffers",
    callback = function(ev)
      if ev.match == "plantuml" then
        controller().attach(ev.buf)
      elseif attached(ev.buf) then
        controller().detach(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    desc = "PlantView: release buffer resources",
    callback = function(ev)
      if attached(ev.buf) then
        controller().detach(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufFilePost", {
    group = group,
    desc = "PlantView: handle renamed buffers",
    callback = function(ev)
      if attached(ev.buf) then
        controller().on_rename(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    desc = "PlantView: stop compilations and clean up",
    callback = function()
      if package.loaded["plantview.controller"] then
        controller().shutdown()
      end
    end,
  })
end

return M
