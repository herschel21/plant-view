---@mod plantview.commands User commands
---
--- Commands only parse and validate arguments, then delegate to the public
--- API in `plantview` (which delegates to the controller).

local backend = require("plantview.compiler.backend")
local notify = require("plantview.utils.notify")

local M = {}

---@param arglead string
---@return string[]
function M.complete_formats(arglead)
  return vim.tbl_filter(function(f)
    return f:sub(1, #arglead) == arglead
  end, backend.order)
end

---@param name string
---@param fn fun(args: table)
---@param opts table
local function command(name, fn, opts)
  vim.api.nvim_create_user_command(name, function(args)
    local ok, err = pcall(fn, args)
    if not ok then
      notify.error(("%s failed: %s"):format(name, tostring(err)))
    end
  end, opts)
end

function M.create()
  local api = require("plantview")

  command("PlantViewCompile", function(args)
    local format = args.args ~= "" and args.args or nil
    if format and not backend.is_valid(format) then
      notify.error(("invalid format '%s' (expected one of: %s)"):format(format, table.concat(backend.order, ", ")))
      return
    end
    api.compile({ format = format })
  end, {
    nargs = "?",
    complete = M.complete_formats,
    desc = "PlantView: compile the current diagram [pdf|png|svg|txt|utxt]",
  })

  command("PlantViewOpen", function()
    api.open()
  end, { nargs = 0, desc = "PlantView: open the generated artifact" })

  command("PlantViewStop", function()
    api.stop()
  end, { nargs = 0, desc = "PlantView: stop the running compilation" })

  command("PlantViewClean", function(args)
    api.clean({ all = args.bang })
  end, {
    nargs = 0,
    bang = true,
    desc = "PlantView: remove generated files (! = whole project output directory)",
  })

  command("PlantViewInfo", function()
    api.info()
  end, { nargs = 0, desc = "PlantView: show compiler and buffer information" })

  command("PlantViewToggle", function()
    api.toggle()
  end, { nargs = 0, desc = "PlantView: toggle automatic compilation" })
end

return M
