---@mod plantview.info :PlantViewInfo report
---
--- Builds a human readable report about the compiler and the current buffer
--- and shows it in a scratch buffer. The compiler version is fetched
--- asynchronously and filled in when available.

local compiler = require("plantview.compiler")
local config = require("plantview.config")
local detect = require("plantview.compiler.detect")
local state = require("plantview.state")
local logger = require("plantview.utils.logger")

local M = {}

M.VERSION = "0.1.0"

local function fmt_time(t)
  return t and os.date("%Y-%m-%d %H:%M:%S", t) or "-"
end

---Build report lines.
---@param bufnr integer
---@param version_text string
---@return string[]
function M.lines(bufnr, version_text)
  local cfg = config.get()
  local v = vim.version()
  local lines = {
    "PlantView.nvim " .. M.VERSION,
    "",
    "Environment",
    ("  Neovim            %d.%d.%d"):format(v.major, v.minor, v.patch),
    "",
    "Compiler",
    ("  backend           %s"):format(cfg.compiler.backend),
    ("  executable        %s"):format(cfg.compiler.executable),
  }
  local info, err = detect.resolve(cfg.compiler.executable)
  if info then
    vim.list_extend(lines, {
      ("  resolved path     %s"):format(info.path),
      ("  real path         %s"):format(info.realpath),
      ("  version           %s"):format(version_text),
    })
  else
    lines[#lines + 1] = ("  status            ERROR: %s"):format(err and err.message or "not found")
  end
  lines[#lines + 1] = ("  extra arguments   %s"):format(#cfg.compiler.args > 0 and table.concat(cfg.compiler.args, " ") or "-")
  lines[#lines + 1] = ""

  local st = state.get(bufnr)
  lines[#lines + 1] = "Buffer"
  if not st then
    lines[#lines + 1] = "  PlantView is not attached to the current buffer."
  else
    local status = assert(require("plantview.controller").status(bufnr))
    local source = vim.api.nvim_buf_get_name(bufnr)
    vim.list_extend(lines, {
      ("  source            %s"):format(source ~= "" and source or "[No Name]"),
      ("  status            %s%s"):format(status.status, status.stale and " (artifact is stale)" or ""),
      ("  format            %s"):format(st.format),
      ("  auto compile      %s"):format(st.auto and "on" or "off"),
      ("  generation        %d"):format(st.generation),
    })
    if source ~= "" then
      local paths = compiler.paths(vim.fs.normalize(source))
      vim.list_extend(lines, {
        ("  project root      %s"):format(paths.root),
        ("  output directory  %s"):format(paths.dir),
      })
    end
    if st.artifact then
      lines[#lines + 1] = ("  artifact          %s (%s)"):format(st.artifact.path, fmt_time(st.artifact.time))
      for i = 2, #(st.artifact.paths or {}) do
        lines[#lines + 1] = ("                    %s"):format(st.artifact.paths[i])
      end
    else
      lines[#lines + 1] = "  artifact          -"
    end
    local r = st.last_result
    if r then
      vim.list_extend(lines, {
        "",
        "Last compilation",
        ("  result            %s%s"):format(r.status, r.kind and (" (" .. r.kind .. ")") or ""),
        ("  mode              %s"):format(r.mode or "-"),
        ("  exit code         %s"):format(r.code ~= nil and tostring(r.code) or "-"),
        ("  duration          %s"):format(r.duration_ms and ("%.0f ms"):format(r.duration_ms) or "-"),
      })
      if r.cmd then
        lines[#lines + 1] = "  command           " .. table.concat(
          vim.tbl_map(function(a)
            return a:find("[%s'\"]") and ("%q"):format(a) or a
          end, r.cmd),
          " "
        )
      end
      if r.message then
        lines[#lines + 1] = "  message           " .. r.message
      end
      local function block(title, text)
        text = vim.trim(text or "")
        if text ~= "" then
          lines[#lines + 1] = "  " .. title .. ":"
          for _, l in ipairs(vim.split(text, "\n")) do
            lines[#lines + 1] = "    " .. l
          end
        end
      end
      if r.render_stderr then
        block("stderr (rendering)", r.render_stderr)
        block("syntax check", r.stderr)
      else
        block("stderr", r.stderr)
      end
    end
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = "Recent log"
  local entries = logger.entries(15)
  if #entries == 0 then
    lines[#lines + 1] = "  (empty)"
  end
  for _, e in ipairs(entries) do
    lines[#lines + 1] = "  " .. e
  end
  return lines
end

---@param buf integer
---@param lines string[]
local function render(buf, lines)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

---Show the report for `bufnr` in a scratch split.
---@param bufnr integer
---@return integer report buffer
function M.show(bufnr)
  local cfg = config.get()
  -- Re-detect: the user may have just installed or upgraded PlantUML.
  detect.invalidate(cfg.compiler.executable)
  local info = detect.resolve(cfg.compiler.executable)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "plantview_info"
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true, desc = "Close PlantView info" })
  render(buf, M.lines(bufnr, info and "detecting..." or "-"))
  vim.cmd("botright split")
  vim.api.nvim_win_set_buf(0, buf)

  if info then
    detect.version(info, function(version, err)
      render(buf, M.lines(bufnr, version or ("ERROR: " .. tostring(err))))
    end, cfg.compile.timeout)
  end
  return buf
end

return M
