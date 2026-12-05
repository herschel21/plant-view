---@mod plantview.config Configuration: defaults, validation and merging
---
--- The configuration is described by a schema. User options are validated
--- against it *before* merging; unknown keys and wrongly typed values raise an
--- error that lists every problem. Lists (e.g. `compiler.args`) replace the
--- default instead of being merged index-by-index.

local backend = require("plantview.compiler.backend")

local M = {}

---@class plantview.Config
---@field auto_compile boolean
---@field debug boolean
---@field compile plantview.CompileConfig
---@field output plantview.OutputConfig
---@field compiler plantview.CompilerConfig
---@field viewer plantview.ViewerConfig
---@field diagnostics plantview.DiagnosticsConfig

---@class plantview.CompileConfig
---@field format string
---@field debounce integer
---@field on_save boolean
---@field on_change boolean
---@field save_before_compile boolean
---@field timeout integer
---@field notify_success boolean

---@class plantview.OutputConfig
---@field directory string
---@field clean_on_exit boolean
---@field root_markers string[]

---@class plantview.CompilerConfig
---@field backend string
---@field executable string
---@field args string[]

---@class plantview.ViewerConfig
---@field auto_open boolean
---@field command nil|string|string[]|fun(path: string, format: string)

---@class plantview.DiagnosticsConfig
---@field enabled boolean
---@field location_list boolean
---@field notify boolean

---@return plantview.Config
local function defaults()
  return {
    auto_compile = true,
    debug = false,
    compile = {
      format = "pdf",
      debounce = 1000,
      on_save = true,
      on_change = true,
      save_before_compile = true,
      timeout = 30000,
      notify_success = false,
    },
    output = {
      directory = ".plantview",
      clean_on_exit = false,
      root_markers = { ".git", ".hg", ".svn", ".plantview" },
    },
    compiler = {
      backend = "executable",
      executable = "plantuml",
      args = {},
    },
    viewer = {
      auto_open = false,
      command = nil,
    },
    diagnostics = {
      enabled = true,
      location_list = true,
      notify = true,
    },
  }
end

M.defaults = defaults

-- Schema ---------------------------------------------------------------------

local function is_string_list(v)
  if type(v) ~= "table" or not vim.islist(v) then
    return false
  end
  for _, item in ipairs(v) do
    if type(item) ~= "string" then
      return false
    end
  end
  return true
end

local function non_empty_string(v)
  return type(v) == "string" and vim.trim(v) ~= ""
end

local function non_negative_integer(v)
  return type(v) == "number" and v >= 0 and math.floor(v) == v
end

local function positive_integer(v)
  return type(v) == "number" and v > 0 and math.floor(v) == v
end

---@class plantview.SchemaField
---@field check? fun(v: any): boolean
---@field expected? string
---@field optional boolean|nil value may be nil after merging
---@field fields table<string, plantview.SchemaField>|nil nested table schema

local function field(check, expected, optional)
  return { check = check, expected = expected, optional = optional }
end

local function boolean()
  return field(function(v)
    return type(v) == "boolean"
  end, "boolean")
end

local function enum(values)
  return field(function(v)
    return vim.tbl_contains(values, v)
  end, "one of: " .. table.concat(values, ", "))
end

---@type table<string, plantview.SchemaField>
local schema = {
  auto_compile = boolean(),
  debug = boolean(),
  compile = {
    fields = {
      format = enum(backend.order),
      debounce = field(non_negative_integer, "non-negative integer (milliseconds)"),
      on_save = boolean(),
      on_change = boolean(),
      save_before_compile = boolean(),
      timeout = field(positive_integer, "positive integer (milliseconds)"),
      notify_success = boolean(),
    },
  },
  output = {
    fields = {
      directory = field(non_empty_string, "non-empty string"),
      clean_on_exit = boolean(),
      root_markers = field(is_string_list, "list of strings"),
    },
  },
  compiler = {
    fields = {
      backend = enum({ "executable" }),
      executable = field(non_empty_string, "non-empty string"),
      args = field(is_string_list, "list of strings"),
    },
  },
  viewer = {
    fields = {
      auto_open = boolean(),
      command = field(function(v)
        return v == nil
          or non_empty_string(v)
          or (is_string_list(v) and #v > 0)
          or vim.is_callable(v)
      end, "nil, a command name, a non-empty list of strings, or a function", true),
    },
  },
  diagnostics = {
    fields = {
      enabled = boolean(),
      location_list = boolean(),
      notify = boolean(),
    },
  },
}

local function describe(v)
  if type(v) == "string" then
    return ("%q"):format(v)
  end
  return ("%s (%s)"):format(vim.inspect(v), type(v))
end

---Validate a (partial) user table against a schema.
---@param user table
---@param sch table<string, plantview.SchemaField>
---@param prefix string
---@param errors string[]
local function validate(user, sch, prefix, errors)
  for key, value in pairs(user) do
    local name = prefix .. tostring(key)
    local spec = sch[key]
    if spec == nil then
      local known = vim.tbl_keys(sch)
      table.sort(known)
      errors[#errors + 1] = ("%s: unknown option (valid options: %s)"):format(name, table.concat(known, ", "))
    elseif spec.fields then
      if type(value) ~= "table" then
        errors[#errors + 1] = ("%s: expected table, got %s"):format(name, describe(value))
      else
        validate(value, spec.fields, name .. ".", errors)
      end
    elseif not spec.check(value) then
      errors[#errors + 1] = ("%s: expected %s, got %s"):format(name, spec.expected, describe(value))
    end
  end
end

---Merge a validated user table into defaults following the schema: nested
---tables are merged, every other value (including lists) is replaced.
local function merge(base, user, sch)
  for key, value in pairs(user) do
    local spec = sch[key]
    if spec.fields then
      merge(base[key], value, spec.fields)
    elseif type(value) == "table" then
      base[key] = vim.deepcopy(value)
    else
      base[key] = value
    end
  end
  return base
end

---Validate and merge user options with the defaults.
---@param opts table|nil
---@return plantview.Config|nil config
---@return string[]|nil errors
function M.resolve(opts)
  if opts == nil then
    return defaults(), nil
  end
  if type(opts) ~= "table" then
    return nil, { ("setup(): expected a table, got %s"):format(describe(opts)) }
  end
  local errors = {}
  validate(opts, schema, "", errors)
  if #errors > 0 then
    return nil, errors
  end
  return merge(defaults(), opts, schema), nil
end

---@type plantview.Config
local current = defaults()

---Apply user options. Raises an error describing every invalid option.
---@param opts table|nil
---@return plantview.Config
function M.setup(opts)
  local resolved, errors = M.resolve(opts)
  if not resolved then
    error("plantview: invalid configuration:\n  - " .. table.concat(errors or {}, "\n  - "), 0)
  end
  current = resolved
  return current
end

---@return plantview.Config
function M.get()
  return current
end

---Reset to defaults (used by tests).
function M.reset()
  current = defaults()
end

return M
