local detect = require("plantview.compiler.detect")
local h = require("tests.helpers")

describe("compiler.detect", function()
  before_each(function()
    detect.invalidate()
  end)
  after_each(h.cleanup)

  it("resolves an absolute executable path", function()
    local info = assert(detect.resolve(h.fake))
    assert.equals(h.fake, info.path)
  end)

  it("resolves executables from $PATH", function()
    local info, err = detect.resolve("sh")
    assert.is_nil(err)
    assert.truthy(info.path:match("^/"))
  end)

  it("reports a missing executable", function()
    local info, err = detect.resolve("plantview-definitely-missing")
    assert.is_nil(info)
    assert.equals("missing_executable", err.kind)
    assert.truthy(err.message:find("not found", 1, true))
  end)

  it("reports a non-executable file", function()
    local dir = h.tmpdir()
    local f = h.write(dir .. "/plantuml", "#!/bin/sh\n")
    local info, err = detect.resolve(f)
    assert.is_nil(info)
    assert.truthy(err.message:find("not executable", 1, true))
  end)

  it("caches results until invalidated", function()
    local a = detect.resolve(h.fake)
    assert.equals(a, detect.resolve(h.fake))
    detect.invalidate(h.fake)
    assert.are_not.equal(a, detect.resolve(h.fake))
  end)

  it("fetches the version once and caches it", function()
    local log = h.tmpdir() .. "/log"
    vim.env.FAKE_LOG = log
    local info = assert(detect.resolve(h.fake))
    local got = {}
    detect.version(info, function(v)
      got[#got + 1] = v
    end)
    detect.version(info, function(v)
      got[#got + 1] = v
    end)
    h.wait_for(function()
      return #got == 2
    end)
    detect.version(info, function(v)
      got[#got + 1] = v
    end)
    h.wait_for(function()
      return #got == 3
    end)
    vim.env.FAKE_LOG = nil
    assert.same({ "9.9.9", "9.9.9", "9.9.9" }, got)
    assert.equals(1, #vim.split(vim.trim(h.read(log)), "\n"))
  end)

  it("parses real PlantUML version output", function()
    assert.equals("1.2020.02", detect.parse_version("PlantUML version 1.2020.02 (Sun Mar 01 2020)\n(GPL source distribution)"))
  end)

  if h.has_plantuml then
    it("detects the installed plantuml and its version", function()
      local info = assert(detect.resolve("plantuml"))
      local version
      detect.version(info, function(v)
        version = v or false
      end)
      h.wait_for(function()
        return version ~= nil
      end, 60000)
      assert.truthy(version and version:match("%d"), tostring(version))
    end)
  end
end)
