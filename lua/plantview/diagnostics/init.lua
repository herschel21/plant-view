---@mod plantview.diagnostics Diagnostics publication
---
--- Converts failed compilation results into `vim.diagnostic` entries for the
--- source buffer and a location list for every window showing it. Location
--- lists created by PlantView are recognised by their title, so user or
--- other-plugin location lists are never overwritten or cleared.

local config = require("plantview.config")
local parser = require("plantview.diagnostics.parser")

local M = {}

M.TITLE = "PlantView"

local ns = vim.api.nvim_create_namespace("plantview")

---@return integer
function M.namespace()
  return ns
end

---Diagnostic items for a failed compilation result. Always returns at least
---one item for compile errors so the failure is visible somewhere.
---@param result plantview.CompileResult
---@return plantview.DiagnosticItem[]
function M.items_from_result(result)
  local text = result.stderr or ""
  if result.mode == "file" then
    text = text .. "\n" .. (result.stdout or "")
  end
  local items = parser.parse(text, { source = result.source })
  if #items == 0 then
    items = { { text = result.message or "compilation failed", type = "E", priority = 0, rule = "fallback" } }
  end
  return items
end

---@param bufnr integer
---@return integer[]
local function windows_showing(bufnr)
  local wins = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == bufnr then
      wins[#wins + 1] = win
    end
  end
  return wins
end

---@param win integer
---@return boolean
local function owns_loclist(win)
  local title = vim.fn.getloclist(win, { title = 0 }).title or ""
  return title:sub(1, #M.TITLE) == M.TITLE
end

---Set (or clear, with an empty list) PlantView's location list in every
---window that displays `bufnr`.
---@param bufnr integer
---@param items plantview.DiagnosticItem[]
function M.set_loclist(bufnr, items)
  local cfg = config.get().diagnostics
  if not (cfg.enabled and cfg.location_list) or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local title = ("%s: %s"):format(M.TITLE, vim.fs.basename(vim.api.nvim_buf_get_name(bufnr)))
  local loc = {}
  for _, item in ipairs(items) do
    loc[#loc + 1] = {
      bufnr = item.filename == nil and bufnr or nil,
      filename = item.filename,
      lnum = item.lnum or 0,
      col = item.lnum and 1 or 0,
      text = item.text,
      type = item.type,
      valid = 1,
    }
  end
  for _, win in ipairs(windows_showing(bufnr)) do
    if owns_loclist(win) then
      vim.fn.setloclist(win, {}, "r", { title = title, items = loc })
    elseif #loc > 0 then
      vim.fn.setloclist(win, {}, " ", { title = title, items = loc })
    end
  end
end

---Publish diagnostics for a buffer.
---@param bufnr integer
---@param items plantview.DiagnosticItem[]
function M.publish(bufnr, items)
  local cfg = config.get().diagnostics
  if not cfg.enabled or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local last = math.max(0, vim.api.nvim_buf_line_count(bufnr) - 1)
  local diags = {}
  for _, item in ipairs(items) do
    if item.filename == nil then
      diags[#diags + 1] = {
        lnum = math.min(math.max((item.lnum or 1) - 1, 0), last),
        col = 0,
        message = item.text,
        severity = item.type == "W" and vim.diagnostic.severity.WARN or vim.diagnostic.severity.ERROR,
        source = "plantuml",
      }
    end
  end
  vim.diagnostic.set(ns, bufnr, diags)
  M.set_loclist(bufnr, items)
end

---Remove PlantView diagnostics and location lists for a buffer.
---@param bufnr integer
function M.clear(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.diagnostic.reset(ns, bufnr)
  M.set_loclist(bufnr, {})
end

return M
