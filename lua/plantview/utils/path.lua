---@mod plantview.utils.path Path helpers
---
--- Pure path manipulation plus a handful of small, synchronous `vim.uv`
--- filesystem helpers. Nothing in here spawns processes.

local uv = vim.uv or vim.loop

local M = {}

---Normalize a path without expanding environment variables (a file name may
---legitimately contain `$`).
---@param p string
---@return string
function M.normalize(p)
  return vim.fs.normalize(p, { expand_env = false })
end

---@param p string
---@return boolean
function M.is_absolute(p)
  return p:sub(1, 1) == "/" or p:match("^%a:[/\\]") ~= nil
end

---Join path segments.
---@param ... string
---@return string
function M.join(...)
  return M.normalize(table.concat({ ... }, "/"))
end

---Make `p` absolute (relative to the current working directory) and normalized.
---A leading `~` is expanded to the home directory.
---@param p string
---@return string
function M.absolute(p)
  if p:sub(1, 1) == "~" then
    p = (uv.os_homedir() or "~") .. p:sub(2)
  end
  if not M.is_absolute(p) then
    p = (uv.cwd() or ".") .. "/" .. p
  end
  -- Collapse "." and ".." segments.
  local parts = {}
  for seg in M.normalize(p):gmatch("[^/]+") do
    if seg == ".." then
      if #parts > 0 then
        table.remove(parts)
      end
    elseif seg ~= "." then
      parts[#parts + 1] = seg
    end
  end
  return "/" .. table.concat(parts, "/")
end

---@param p string
---@return string
function M.dirname(p)
  return vim.fs.dirname(p)
end

---@param p string
---@return string
function M.basename(p)
  return vim.fs.basename(p)
end

---File name without its final extension (`/a/b.puml` -> `b`).
---@param p string
---@return string
function M.stem(p)
  local name = M.basename(p)
  local stem = name:match("^(.+)%.[^.]+$")
  return stem or name
end

---Return `path` relative to `base`, or nil when `path` is not inside `base`.
---Returns "" when both are equal.
---@param path string
---@param base string
---@return string|nil
function M.relative(path, base)
  path, base = M.normalize(path), M.normalize(base)
  if path == base then
    return ""
  end
  if base == "/" then
    return path:sub(2)
  end
  if path:sub(1, #base + 1) == base .. "/" then
    return path:sub(#base + 2)
  end
  return nil
end

---True when `path` is `dir` or lies below it.
---@param path string
---@param dir string
---@return boolean
function M.is_within(path, dir)
  return M.relative(path, dir) ~= nil
end

---@param p string
---@return uv.fs_stat.result|nil
function M.stat(p)
  return uv.fs_stat(p)
end

---@param p string
---@return boolean
function M.exists(p)
  return uv.fs_stat(p) ~= nil
end

---@param p string
---@return boolean
function M.is_dir(p)
  local st = uv.fs_stat(p)
  return st ~= nil and st.type == "directory"
end

---Create a directory and all missing parents.
---@param dir string
---@return boolean ok
---@return string|nil err
function M.mkdir_p(dir)
  dir = M.normalize(dir)
  if M.is_dir(dir) then
    return true
  end
  local missing = {}
  local cur = dir
  while cur and cur ~= "" and not M.exists(cur) do
    table.insert(missing, 1, cur)
    local parent = M.dirname(cur)
    if parent == cur then
      break
    end
    cur = parent
  end
  for _, d in ipairs(missing) do
    local ok, err, name = uv.fs_mkdir(d, 493) -- 0755
    if not ok and name ~= "EEXIST" then
      return false, ("cannot create directory %s: %s"):format(d, err)
    end
  end
  if not M.is_dir(dir) then
    return false, ("%s exists but is not a directory"):format(dir)
  end
  return true
end

---List the entries of a directory.
---@param dir string
---@return {name: string, type: string}[]
function M.scandir(dir)
  local entries = {}
  local handle = uv.fs_scandir(dir)
  if not handle then
    return entries
  end
  while true do
    local name, typ = uv.fs_scandir_next(handle)
    if not name then
      break
    end
    if not typ then
      local st = uv.fs_lstat(dir .. "/" .. name)
      typ = st and st.type or "file"
    end
    entries[#entries + 1] = { name = name, type = typ }
  end
  return entries
end

---Recursively remove a file or directory. Symbolic links are removed, never
---followed.
---@param p string
---@return boolean ok
---@return string|nil err
function M.rm_rf(p)
  local st = uv.fs_lstat(p)
  if not st then
    return true
  end
  if st.type == "directory" then
    for _, entry in ipairs(M.scandir(p)) do
      local ok, err = M.rm_rf(p .. "/" .. entry.name)
      if not ok then
        return false, err
      end
    end
    local ok, err = uv.fs_rmdir(p)
    if not ok then
      return false, err
    end
    return true
  end
  local ok, err = uv.fs_unlink(p)
  if not ok then
    return false, err
  end
  return true
end

---Remove `dir` if it is an empty directory. Returns true when removed.
---@param dir string
---@return boolean
function M.rmdir_if_empty(dir)
  if not M.is_dir(dir) or #M.scandir(dir) > 0 then
    return false
  end
  return uv.fs_rmdir(dir) == true
end

---Find the project root for `source` by walking up looking for `markers`.
---Falls back to the directory containing `source`.
---@param source string absolute file path
---@param markers string[]
---@return string
function M.find_root(source, markers)
  local root = nil
  if #markers > 0 then
    root = vim.fs.root(source, markers)
  end
  return M.normalize(root or M.dirname(source))
end

return M
