---@mod plantview.compiler.backend Output formats and command-line construction
---
--- Pure module: knows the supported output formats and how to build the
--- argument vector for the `plantuml` executable. It never touches buffers,
--- the filesystem or processes, which keeps it trivially testable.

local M = {}

---@class plantview.FormatSpec
---@field name string format name used in configuration and commands
---@field flag string PlantUML command-line flag selecting the format
---@field ext string extension of the published artifact
---@field produced string[] extensions PlantUML may write for this format
---@field text boolean true for plain-text (ASCII art) formats

---@type table<string, plantview.FormatSpec>
M.formats = {
  pdf = { name = "pdf", flag = "-tpdf", ext = "pdf", produced = { "pdf" }, text = false },
  png = { name = "png", flag = "-tpng", ext = "png", produced = { "png" }, text = false },
  svg = { name = "svg", flag = "-tsvg", ext = "svg", produced = { "svg" }, text = false },
  -- PlantUML writes `.atxt` for -txt (older/newer releases differ, so `.txt`
  -- is accepted too). We publish it as `.txt`.
  txt = { name = "txt", flag = "-txt", ext = "txt", produced = { "atxt", "txt" }, text = true },
  -- Published as `.utxt.txt` so it never collides with the `txt` artifact
  -- while still being recognised as plain text by viewers.
  utxt = { name = "utxt", flag = "-utxt", ext = "utxt.txt", produced = { "utxt" }, text = true },
}

---Formats in display / completion order.
M.order = { "pdf", "png", "svg", "txt", "utxt" }

---Arguments PlantView always passes. `-stdrpt:1` makes PlantUML print a
---structured error report (on stderr) that includes the error label.
M.report_args = { "-stdrpt:1" }

---@param name string
---@return plantview.FormatSpec|nil
function M.get(name)
  return M.formats[name]
end

---@param name any
---@return boolean
function M.is_valid(name)
  return type(name) == "string" and M.formats[name] ~= nil
end

---@class plantview.BuildArgsOpts
---@field executable string absolute path of the plantuml executable
---@field args string[] extra user arguments
---@field format string
---@field source string|nil absolute source path (file mode)
---@field output_dir string|nil directory PlantUML writes into (file mode)
---@field pipe boolean|nil read the diagram from stdin, write it to stdout
---@field filename string|nil value of %filename() in pipe mode

---Build the argv for a compilation. Never involves a shell: every element is
---passed to the process verbatim.
---@param opts plantview.BuildArgsOpts
---@return string[]
function M.build_args(opts)
  local spec = M.formats[opts.format]
  if not spec then
    error(("unknown format '%s'"):format(tostring(opts.format)), 2)
  end
  local argv = { opts.executable }
  vim.list_extend(argv, opts.args or {})
  vim.list_extend(argv, M.report_args)
  if opts.pipe then
    -- Buffer contents are sent as UTF-8 (Neovim's internal encoding).
    vim.list_extend(argv, { "-charset", "UTF-8" })
    if opts.filename then
      vim.list_extend(argv, { "-filename", opts.filename })
    end
    vim.list_extend(argv, { spec.flag, "-pipe" })
  else
    assert(opts.source and opts.output_dir, "file mode requires source and output_dir")
    vim.list_extend(argv, { spec.flag, "-o", opts.output_dir, opts.source })
  end
  return argv
end

---Argv for a syntax-only check of a diagram read from stdin. Used to recover
---error locations when PlantUML cannot render its error report in the
---requested format (it throws for PDF).
---@param executable string
---@param args string[]|nil
---@return string[]
function M.syntax_args(executable, args)
  local argv = { executable }
  vim.list_extend(argv, args or {})
  vim.list_extend(argv, { "-charset", "UTF-8", "-syntax" })
  return argv
end

---@param executable string
---@return string[]
function M.version_args(executable)
  return { executable, "-version" }
end

return M
