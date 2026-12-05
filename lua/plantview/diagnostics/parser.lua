---@mod plantview.diagnostics.parser PlantUML compiler output parser
---
--- PlantUML's error output differs between versions, input modes and error
--- types, so parsing is done by an ordered list of independent rules. Every
--- rule scans the output and emits zero or more items; items that refer to
--- the same location are merged afterwards, keeping the most specific
--- message. Add support for a new format with `register()`.
---
--- Formats handled out of the box (verified against PlantUML 1.2020.02):
---
---   -stdrpt:1 report      status=ERROR / lineNumber=N / label=TEXT
---   file mode             Error line N in file: PATH
---   pipe mode             ERROR / N / TEXT        (three lines on stderr)
---   no diagram            No diagram found / Warning: no image in PATH
---   Java problems         Exception in thread ... / java.lang.*Error
---
--- PlantUML reports *0-based* line numbers; items use 1-based numbers.

local M = {}

---@class plantview.DiagnosticItem
---@field filename string|nil absolute path; nil means the compiled source
---@field lnum integer|nil 1-based line number; nil when unknown
---@field text string
---@field type "E"|"W"
---@field priority? integer higher wins when merging messages (default 0)
---@field rule? string name of the rule that produced the item (set by the parser)

---@class plantview.ParseContext
---@field source string absolute path of the compiled source
---@field line_offset integer added to PlantUML line numbers (default 1)

---@alias plantview.ParserRule fun(lines: string[], ctx: plantview.ParseContext, emit: fun(item: plantview.DiagnosticItem))

---@type {name: string, fn: plantview.ParserRule}[]
M.rules = {}

---Register a parser rule.
---@param name string
---@param fn plantview.ParserRule
---@param position integer|nil insertion index (default: append)
function M.register(name, fn, position)
  for i, rule in ipairs(M.rules) do
    if rule.name == name then
      table.remove(M.rules, i)
      break
    end
  end
  table.insert(M.rules, position or (#M.rules + 1), { name = name, fn = fn })
end

local GENERIC_SUMMARY = "Some diagram description contains errors"

local function to_lnum(n, ctx)
  local num = tonumber(n)
  if not num then
    return nil
  end
  return math.max(1, num + ctx.line_offset)
end

-- -stdrpt:1 -------------------------------------------------------------------
M.register("stdrpt", function(lines, ctx, emit)
  local block = nil
  local function flush()
    if block and block.status == "ERROR" then
      emit({
        lnum = to_lnum(block.lineNumber, ctx),
        text = block.label or "Syntax error",
        type = "E",
        priority = block.label and 3 or 1,
      })
    end
    block = nil
  end
  for _, line in ipairs(lines) do
    local key, value = line:match("^(%w+)=(.*)$")
    if key == "protocolVersion" then
      flush()
      block = {}
    elseif key and block then
      block[key] = vim.trim(value)
    else
      flush()
    end
  end
  flush()
end)

-- Error line N in file: PATH --------------------------------------------------
M.register("error_line", function(lines, ctx, emit)
  for _, line in ipairs(lines) do
    local n, file = line:match("^%s*Error line (%d+) in file: (.+)$")
    if n then
      emit({ lnum = to_lnum(n, ctx), filename = vim.trim(file), text = "Syntax error", type = "E", priority = 1 })
    end
  end
end)

-- Pipe mode: ERROR / N / label ------------------------------------------------
M.register("pipe_error", function(lines, ctx, emit)
  for i, line in ipairs(lines) do
    if vim.trim(line) == "ERROR" and lines[i + 1] and lines[i + 1]:match("^%s*%d+%s*$") then
      local label = lines[i + 2] and vim.trim(lines[i + 2]) or ""
      if label == "" or label == GENERIC_SUMMARY then
        label = "Syntax error"
      end
      emit({ lnum = to_lnum(lines[i + 1], ctx), text = label, type = "E", priority = label ~= "Syntax error" and 2 or 1 })
    end
  end
end)

-- No diagram ------------------------------------------------------------------
M.register("no_diagram", function(lines, _, emit)
  for _, line in ipairs(lines) do
    if line:match("No diagram found") or line:match("^Warning: no image in") then
      emit({ text = "No diagram found (missing @startuml ... @enduml?)", type = "E", priority = 2 })
      return
    end
  end
end)

-- Java exceptions / fatal errors -----------------------------------------------
M.register("java", function(lines, _, emit)
  for _, line in ipairs(lines) do
    if
      line:match("^Exception in thread")
      or line:match("^%s*java%.[%w%.]+Error")
      or line:match("^%s*java%.[%w%.]+Exception")
      or line:match("^Error: ")
      or line:match("Cannot find JVM")
    then
      emit({ text = vim.trim(line), type = "E", priority = 2 })
      return
    end
  end
end)

---Merge items that describe the same location. Two items match when they
---have the same line number and either the same file or at least one of
---them does not name a file (stdrpt / pipe reports never do). The message
---with the highest priority wins.
---@param items plantview.DiagnosticItem[]
---@return plantview.DiagnosticItem[]
local function merge(items)
  local merged = {}
  for _, item in ipairs(items) do
    local existing
    for _, m in ipairs(merged) do
      if m.lnum == item.lnum and (m.filename == nil or item.filename == nil or m.filename == item.filename) then
        existing = m
        break
      end
    end
    if existing then
      if item.priority > existing.priority then
        existing.text, existing.priority, existing.rule = item.text, item.priority, item.rule
      end
      existing.filename = existing.filename or item.filename
    else
      merged[#merged + 1] = vim.deepcopy(item)
    end
  end
  return merged
end

---Parse compiler output into diagnostic items.
---@param text string combined compiler output
---@param ctx plantview.ParseContext|{source: string}
---@return plantview.DiagnosticItem[]
function M.parse(text, ctx)
  ctx = vim.tbl_extend("keep", ctx, { line_offset = 1 })
  local lines = vim.split(text or "", "\r?\n")
  local items = {}
  for _, rule in ipairs(M.rules) do
    local ok, err = pcall(rule.fn, lines, ctx, function(item)
      item.rule = rule.name
      item.priority = item.priority or 0
      item.type = item.type or "E"
      items[#items + 1] = item
    end)
    if not ok then
      require("plantview.utils.logger").error("diagnostics rule %s failed: %s", rule.name, tostring(err))
    end
  end
  items = merge(items)
  -- Normalise file names: the compiled source is represented by nil.
  for _, item in ipairs(items) do
    if item.filename and vim.fs.normalize(item.filename) == vim.fs.normalize(ctx.source) then
      item.filename = nil
    end
  end
  table.sort(items, function(a, b)
    return (a.lnum or 0) < (b.lnum or 0)
  end)
  return items
end

return M
