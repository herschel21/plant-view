local compiler = require("plantview.compiler")
local config = require("plantview.config")
local output = require("plantview.compiler.output")
local h = require("tests.helpers")

local function compile(req)
  local result
  local handle = compiler.compile(req, function(r)
    result = r
  end)
  return handle, function(timeout)
    h.wait_for(function()
      return result
    end, timeout or 15000, "compilation result")
    return result
  end
end

local function staging_dirs(dir)
  local found = {}
  for name in vim.fs.dir(dir) do
    if name:find(output.TMP_PREFIX, 1, true) then
      found[#found + 1] = name
    end
  end
  return found
end

describe("compiler (fake plantuml)", function()
  local root
  before_each(function()
    h.reset({ compiler = { executable = h.fake } })
    root = h.tmpdir("proj with spaces")
    vim.fn.mkdir(root .. "/.git", "p")
  end)
  after_each(h.cleanup)

  it("compiles a file and publishes the artifact", function()
    local src = h.write(root .. "/my diagram.puml", h.diagram)
    local _, wait = compile({ source = src, format = "pdf" })
    local r = wait()
    assert.equals("success", r.status)
    assert.equals("file", r.mode)
    assert.equals(root .. "/.plantview/my diagram.pdf", r.artifact)
    assert.truthy(h.read(r.artifact):find("FAKE pdf", 1, true))
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("compiles buffer contents through a pipe", function()
    local src = root .. "/unsaved.puml"
    local _, wait = compile({ source = src, format = "txt", content = "@startuml\nnew content\n@enduml\n" })
    local r = wait()
    assert.equals("success", r.status)
    assert.equals("pipe", r.mode)
    assert.truthy(h.read(r.artifact):find("new content", 1, true))
    assert.truthy(vim.tbl_contains(r.cmd, "-pipe"))
  end)

  it("keeps the last good artifact when compilation fails", function()
    local src = h.write(root .. "/d.puml", h.diagram)
    local r = compile({ source = src, format = "png" })
    r = select(2, compile({ source = src, format = "png" }))()
    assert.equals("success", r.status)
    h.write(src, "@startuml\n' FAKE_FAIL\n@enduml\n")
    local f = select(2, compile({ source = src, format = "png" }))()
    assert.equals("failed", f.status)
    assert.equals("compile_error", f.kind)
    assert.equals(200, f.code)
    -- The fake writes an "error image" like PlantUML does; it must not be published.
    assert.is_nil(h.read(r.artifact):find("FAKE_FAIL", 1, true))
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("does not publish stale results", function()
    local src = h.write(root .. "/d.puml", h.diagram)
    local r = select(2, compile({ source = src, format = "svg", is_current = function() return false end }))()
    assert.equals("stale", r.status)
    assert.is_false(h.exists(root .. "/.plantview/d.svg"))
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("publishes every diagram of a multi-diagram source", function()
    local src = h.write(root .. "/m.puml", "@startuml\n' FAKE_MULTI\n@enduml\n")
    local r = select(2, compile({ source = src, format = "svg" }))()
    assert.equals(2, #r.artifacts)
    assert.equals(root .. "/.plantview/m_001.svg", r.artifacts[2])
  end)

  it("reports a missing executable", function()
    config.setup({ compiler = { executable = "plantview-no-such-binary" } })
    local src = h.write(root .. "/d.puml", h.diagram)
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("failed", r.status)
    assert.equals("missing_executable", r.kind)
    assert.truthy(r.message:find("not found", 1, true))
  end)

  it("classifies crashes", function()
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_CRASH\n@enduml\n")
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("crash", r.kind)
    assert.truthy(r.message:find("OutOfMemoryError", 1, true))
  end)

  it("classifies missing dependencies", function()
    local dir = h.tmpdir()
    local exe = h.write(dir .. "/plantuml", "#!/bin/sh\necho 'Cannot find JVM' >&2\nexit 1\n")
    vim.uv.fs_chmod(exe, 493)
    config.setup({ compiler = { executable = exe } })
    local src = h.write(root .. "/d.puml", h.diagram)
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("missing_dependency", r.kind)
  end)

  it("recovers error locations when PDF error rendering crashes", function()
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_PDF_CRASH\n@enduml\n")
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("compile_error", r.kind)
    assert.equals("line 2: Syntax Error?", r.message)
    assert.truthy(r.render_stderr:find("UnsupportedOperationException", 1, true))
    local items = require("plantview.diagnostics").items_from_result(r)
    assert.equals(1, #items)
    assert.equals(2, items[1].lnum)
    assert.is_false(h.exists(root .. "/.plantview/d.pdf"))
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("keeps real crashes classified as crashes", function()
    -- A Java exception that is not about rendering the error report.
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_CRASH\n@enduml\n")
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("crash", r.kind)
    assert.is_nil(r.render_stderr)
  end)

  it("reports success without output as a failure", function()
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_NOOUTPUT\n@enduml\n")
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("no_output", r.kind)
  end)

  it("times out", function()
    config.setup({ compiler = { executable = h.fake }, compile = { timeout = 200 } })
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_SLEEP 5\n@enduml\n")
    local r = select(2, compile({ source = src, format = "pdf" }))(6000)
    assert.equals("timeout", r.kind)
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("can be cancelled", function()
    local src = h.write(root .. "/d.puml", "@startuml\n' FAKE_SLEEP 5\n@enduml\n")
    local handle, wait = compile({ source = src, format = "pdf" })
    vim.wait(100)
    assert.is_true(handle.cancel("cancelled"))
    local r = wait(5000)
    assert.equals("cancelled", r.status)
    assert.is_false(h.exists(root .. "/.plantview/d.pdf"))
    assert.same({}, staging_dirs(root .. "/.plantview"))
  end)

  it("passes user arguments", function()
    config.setup({ compiler = { executable = h.fake, args = { "-DFOO=bar baz" } } })
    local src = h.write(root .. "/d.puml", h.diagram)
    local r = select(2, compile({ source = src, format = "pdf" }))()
    assert.equals("-DFOO=bar baz", r.cmd[2])
  end)
end)

if h.has_plantuml then
  describe("compiler (real plantuml)", function()
    local root
    before_each(function()
      h.reset()
      root = h.tmpdir("real proj")
      vim.fn.mkdir(root .. "/.git", "p")
    end)
    after_each(h.cleanup)

    local magic = {
      pdf = "%PDF",
      png = "\137PNG",
      svg = "<?xml",
    }

    for _, format in ipairs({ "pdf", "png", "svg", "txt", "utxt" }) do
      it("generates " .. format, function()
        local src = h.write(root .. "/sub dir/arch.puml", h.diagram)
        local r = select(2, compile({ source = src, format = format }))(60000)
        assert.equals("success", r.status, r.message)
        assert.truthy(h.exists(r.artifact))
        local data = h.read(r.artifact)
        if magic[format] then
          assert.equals(magic[format], data:sub(1, #magic[format]))
        else
          assert.truthy(data:find("Alice", 1, true))
          assert.truthy(data:find("hello", 1, true))
        end
      end)
    end

    it("resolves relative !include in pipe mode", function()
      h.write(root .. "/inc/common.iuml", "Bob -> Carol: included\n")
      local r = select(2, compile({
        source = root .. "/main.puml",
        format = "txt",
        content = "@startuml\nAlice -> Bob: hi\n!include inc/common.iuml\n@enduml\n",
      }))(60000)
      assert.equals("success", r.status, r.message)
      assert.truthy(h.read(r.artifact):find("included", 1, true))
    end)

    it("reports syntax errors for PDF output with line numbers", function()
      local src = h.write(root .. "/bad.puml", "@startuml\nAlice -> Bob: hi\nfoo bar baz\n@enduml\n")
      local r = select(2, compile({ source = src, format = "pdf" }))(60000)
      assert.equals("compile_error", r.kind)
      assert.equals("line 3: Syntax Error?", r.message)
      assert.is_false(h.exists(root .. "/.plantview/bad.pdf"))
    end)

    it("reports syntax errors", function()
      local src = h.write(root .. "/bad.puml", "@startuml\nAlice -> Bob: hi\nfoo bar baz\n@enduml\n")
      local r = select(2, compile({ source = src, format = "png" }))(60000)
      assert.equals("compile_error", r.kind)
      assert.is_false(h.exists(root .. "/.plantview/bad.png"))
      assert.truthy(r.stderr:find("Error line 2", 1, true))
    end)
  end)
end
