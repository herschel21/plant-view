---@mod plantview.viewer.ascii ASCII-art preview in a scratch buffer
---
--- Text artifacts (`txt`, `utxt`) are shown in a read-only scratch buffer in
--- a vertical split. The buffer is reused for the same artifact and is
--- refreshed in place after every successful compilation. It is wiped when
--- its last window closes, so nothing leaks.

local M = {}

---@type table<string, integer> artifact path -> scratch buffer
local previews = {}

---@param buf integer
---@param file string
---@return boolean ok
---@return string|nil err
local function load(buf, file)
  local ok, lines = pcall(vim.fn.readfile, file)
  if not ok then
    return false, ("cannot read %s: %s"):format(file, tostring(lines))
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  return true
end

---@param file string
---@return integer|nil
local function existing(file)
  local buf = previews[file]
  if buf and vim.api.nvim_buf_is_valid(buf) then
    return buf
  end
  previews[file] = nil
  return nil
end

---@param file string
---@return integer
local function create(file)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "plantview_ascii"
  pcall(vim.api.nvim_buf_set_name, buf, "plantview://" .. file)
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, desc = "Close PlantView preview", nowait = true })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if previews[file] == buf then
        previews[file] = nil
      end
    end,
  })
  previews[file] = buf
  return buf
end

---Open (or focus) the preview for a text artifact.
---@param file string
---@return boolean ok
---@return string|nil err
function M.open(file)
  local buf = existing(file) or create(file)
  local ok, err = load(buf, file)
  if not ok then
    return false, err
  end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    win = vim.api.nvim_open_win(buf, false, { split = "right", win = 0 })
    vim.wo[win].wrap = false
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].list = false
    vim.wo[win].spell = false
  end
  return true
end

---Reload an open preview after recompilation. No-op if none is open.
---@param file string
function M.refresh(file)
  local buf = existing(file)
  if buf then
    load(buf, file)
  end
end

---@param file string
---@return integer|nil
function M.buffer(file)
  return existing(file)
end

return M
