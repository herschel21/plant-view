---@mod plantview.compiler.output Output locations, staging and safe publication
---
--- Layout: artifacts mirror the source tree below the output directory, so
--- sources with the same basename in different directories never collide.
---
---   <root>/a.puml       -> <root>/.plantview/a.pdf
---   <root>/sub/a.puml   -> <root>/.plantview/sub/a.pdf
---
--- With an *absolute* `output.directory` the full source directory path is
--- mirrored instead (`/out/home/me/proj/a.pdf`) so that different projects
--- sharing the same output directory cannot collide either.
---
--- Compilation writes into a private temporary directory created next to the
--- final location (same filesystem). Only after a successful run are the
--- results moved into place with an atomic rename, so a failed or cancelled
--- compilation never replaces or corrupts the last good artifact.

local uv = vim.uv or vim.loop
local backend = require("plantview.compiler.backend")
local path = require("plantview.utils.path")
local logger = require("plantview.utils.logger")

local M = {}

M.TMP_PREFIX = ".plantview-tmp-"

---@class plantview.OutputPaths
---@field source string absolute source path
---@field root string project root
---@field base string configured output directory (absolute)
---@field project_dir string output directory that corresponds to `root`
---@field dir string directory holding this source's artifacts
---@field stem string source file name without extension

---Compute output locations for a source file.
---@param source string absolute path
---@param cfg plantview.OutputConfig
---@return plantview.OutputPaths
function M.paths(source, cfg)
  local root = path.find_root(source, cfg.root_markers)
  local source_dir = path.dirname(source)
  local directory = cfg.directory
  local base, project_dir, dir
  if directory:sub(1, 1) == "~" or path.is_absolute(directory) then
    base = path.absolute(directory)
    project_dir = path.join(base, root)
    dir = path.join(base, source_dir)
  else
    base = path.absolute(root .. "/" .. directory)
    project_dir = base
    local rel = path.relative(source_dir, root)
    dir = (rel == nil or rel == "") and base or path.join(base, rel)
  end
  return {
    source = source,
    root = root,
    base = base,
    project_dir = project_dir,
    dir = dir,
    stem = path.stem(source),
  }
end

---Path of a published artifact. `index` 0 (default) is the primary artifact;
---additional diagrams of the same source get `_001`, `_002`, ... suffixes.
---@param paths plantview.OutputPaths
---@param format string
---@param index integer|nil
---@return string
function M.artifact_path(paths, format, index)
  local ext = backend.get(format).ext
  if not index or index == 0 then
    return ("%s/%s.%s"):format(paths.dir, paths.stem, ext)
  end
  return ("%s/%s_%03d.%s"):format(paths.dir, paths.stem, index, ext)
end

---Create the output directory and a private staging directory inside it.
---@param paths plantview.OutputPaths
---@return string|nil tmpdir
---@return string|nil err
function M.prepare(paths)
  local ok, err = path.mkdir_p(paths.dir)
  if not ok then
    return nil, err
  end
  local tmp, terr = uv.fs_mkdtemp(paths.dir .. "/" .. M.TMP_PREFIX .. "XXXXXX")
  if not tmp then
    return nil, ("cannot create staging directory in %s: %s"):format(paths.dir, terr)
  end
  return tmp
end

---Write `data` to `file` (binary safe).
---@param file string
---@param data string
---@return boolean ok
---@return string|nil err
function M.write_file(file, data)
  local fd, err = uv.fs_open(file, "w", 420) -- 0644
  if not fd then
    return false, err
  end
  local written, werr = uv.fs_write(fd, data, 0)
  uv.fs_close(fd)
  if not written then
    return false, werr
  end
  return true
end

---@class plantview.StagedFile
---@field path string
---@field name string
---@field mtime {sec: integer, nsec: integer}

---Find the files PlantUML produced in the staging directory, ordered by
---creation (PlantUML writes the diagrams of a file sequentially).
---@param tmpdir string
---@param format string
---@return plantview.StagedFile[]
function M.collect(tmpdir, format)
  local spec = assert(backend.get(format), "invalid format")
  local staged = {}
  for _, entry in ipairs(path.scandir(tmpdir)) do
    if entry.type == "file" then
      for _, ext in ipairs(spec.produced) do
        if entry.name:sub(-(#ext + 1)) == "." .. ext then
          local file = tmpdir .. "/" .. entry.name
          local st = uv.fs_stat(file)
          staged[#staged + 1] = {
            path = file,
            name = entry.name,
            mtime = st and st.mtime or { sec = 0, nsec = 0 },
          }
          break
        end
      end
    end
  end
  table.sort(staged, function(a, b)
    if a.mtime.sec ~= b.mtime.sec then
      return a.mtime.sec < b.mtime.sec
    end
    if a.mtime.nsec ~= b.mtime.nsec then
      return a.mtime.nsec < b.mtime.nsec
    end
    return a.name < b.name
  end)
  return staged
end

---Pattern matching the additional-diagram artifacts of a source.
local function sibling_pattern(paths, format)
  return "^" .. vim.pesc(paths.stem) .. "_(%d%d%d+)%." .. vim.pesc(backend.get(format).ext) .. "$"
end

---Move staged files into place atomically and remove artifacts of diagrams
---that no longer exist (e.g. `a_001.png` after a diagram was deleted).
---@param staged plantview.StagedFile[]
---@param paths plantview.OutputPaths
---@param format string
---@return string[]|nil published
---@return string|nil err
function M.publish(staged, paths, format)
  local published = {}
  for i, file in ipairs(staged) do
    local dest = M.artifact_path(paths, format, i - 1)
    local ok, err = uv.fs_rename(file.path, dest)
    if not ok then
      return nil, ("cannot publish %s: %s"):format(dest, err)
    end
    published[#published + 1] = dest
  end
  local pattern = sibling_pattern(paths, format)
  for _, entry in ipairs(path.scandir(paths.dir)) do
    local index = entry.name:match(pattern)
    if index and tonumber(index) >= #published then
      local stale = paths.dir .. "/" .. entry.name
      logger.debug("removing obsolete artifact %s", stale)
      uv.fs_unlink(stale)
    end
  end
  return published
end

---Remove a staging directory created by `prepare()`.
---@param tmpdir string
function M.cleanup_tmp(tmpdir)
  if not path.basename(tmpdir):find(M.TMP_PREFIX, 1, true) then
    logger.error("refusing to remove %s: not a PlantView staging directory", tmpdir)
    return
  end
  local ok, err = path.rm_rf(tmpdir)
  if not ok then
    logger.warn("cannot remove staging directory %s: %s", tmpdir, tostring(err))
  end
end

---Every existing artifact of a source, for all formats.
---@param paths plantview.OutputPaths
---@return string[]
function M.existing_artifacts(paths)
  local found = {}
  for _, format in ipairs(backend.order) do
    local primary = M.artifact_path(paths, format)
    if uv.fs_stat(primary) then
      found[#found + 1] = primary
    end
    local pattern = sibling_pattern(paths, format)
    for _, entry in ipairs(path.scandir(paths.dir)) do
      if entry.name:match(pattern) then
        found[#found + 1] = paths.dir .. "/" .. entry.name
      end
    end
  end
  return found
end

---Remove empty directories from `dir` up to (and including) `stop`.
local function prune_empty(dir, stop)
  while dir and path.is_within(dir, stop) do
    if not path.rmdir_if_empty(dir) then
      return
    end
    if dir == stop then
      return
    end
    dir = path.dirname(dir)
  end
end

---Remove every artifact of one source.
---@param paths plantview.OutputPaths
---@return string[] removed
function M.clean_source(paths)
  local removed = {}
  for _, file in ipairs(M.existing_artifacts(paths)) do
    if uv.fs_unlink(file) then
      removed[#removed + 1] = file
    end
  end
  prune_empty(paths.dir, paths.project_dir)
  return removed
end

---Remove specific previously published files (used by `clean_on_exit`).
---@param files string[]
---@param stop string directory up to which empty parents are pruned
---@return string[] removed
function M.remove_files(files, stop)
  local removed = {}
  for _, file in ipairs(files) do
    if uv.fs_unlink(file) then
      removed[#removed + 1] = file
      prune_empty(path.dirname(file), stop)
    end
  end
  return removed
end

local function known_artifact(name)
  for _, spec in pairs(backend.formats) do
    if name:sub(-(#spec.ext + 1)) == "." .. spec.ext then
      return true
    end
  end
  return false
end

---Check that `dir` is safe to clean recursively.
---@param paths plantview.OutputPaths
---@return boolean ok
---@return string|nil err
function M.check_clean_all(paths)
  local dir = paths.project_dir
  local home = path.normalize(uv.os_homedir() or "")
  if dir == "/" or dir == home then
    return false, ("refusing to clean %s: it is a system or home directory"):format(dir)
  end
  -- `dir` equal to (or an ancestor of) the project root would mean wiping
  -- generated-looking files from the project itself.
  if path.is_within(paths.root, dir) then
    return false, ("refusing to clean %s: it contains the project root"):format(dir)
  end
  if path.is_within(paths.source, dir) then
    return false, ("refusing to clean %s: it contains the source file"):format(dir)
  end
  return true
end

---Recursively remove PlantView artifacts and staging directories from the
---project's output directory. Only files with a known artifact extension are
---deleted; anything else is left untouched (and keeps its directory alive).
---@param paths plantview.OutputPaths
---@return string[]|nil removed
---@return string|nil err
function M.clean_all(paths)
  local ok, err = M.check_clean_all(paths)
  if not ok then
    return nil, err
  end
  local removed = {}
  local function walk(dir)
    for _, entry in ipairs(path.scandir(dir)) do
      local full = dir .. "/" .. entry.name
      if entry.type == "directory" then
        if entry.name:find(M.TMP_PREFIX, 1, true) == 1 then
          path.rm_rf(full)
          removed[#removed + 1] = full
        else
          walk(full)
          path.rmdir_if_empty(full)
        end
      elseif entry.type == "file" and known_artifact(entry.name) then
        if uv.fs_unlink(full) then
          removed[#removed + 1] = full
        end
      end
    end
  end
  if path.is_dir(paths.project_dir) then
    walk(paths.project_dir)
    prune_empty(paths.project_dir, paths.base)
  end
  return removed
end

return M
