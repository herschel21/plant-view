-- End-to-end: the default configuration with the real PlantUML executable.
local h = require("tests.helpers")
local plantview = require("plantview")
local state = require("plantview.state")

if not h.has_plantuml then
  describe("end to end", function()
    pending("plantuml is not installed")
  end)
  return
end

describe("end to end (real plantuml, default configuration)", function()
  local root
  before_each(function()
    h.reset()
    root = h.tmpdir("e2e project")
    vim.fn.mkdir(root .. "/.git", "p")
  end)
  after_each(function()
    h.reset()
    h.cleanup()
  end)

  it("edits, auto-compiles to .plantview/<name>.pdf and reports errors", function()
    local _, restore = h.capture_notify()
    local file = h.write(root .. "/architecture.puml", h.diagram)
    local buf = h.edit(file)
    assert.is_not_nil(state.get(buf))
    assert.equals(1000, require("plantview.config").get().compile.debounce)

    h.set_lines(buf, "@startuml\nAlice -> Bob: edited\n@enduml")
    assert.equals("pending", plantview.status(buf).status)
    local s = h.wait_status(buf, "success", 60000)
    assert.equals(root .. "/.plantview/architecture.pdf", s.artifact)
    assert.equals("%PDF", h.read(s.artifact):sub(1, 4))
    assert.is_false(vim.bo[buf].modified)

    -- Introduce a syntax error on line 3.
    h.set_lines(buf, "@startuml\nAlice -> Bob: edited\nthis is not plantuml\n@enduml")
    s = h.wait_status(buf, "failed", 60000)
    restore()
    assert.equals("compile_error", s.error_kind)
    assert.is_true(s.stale)
    local diags = vim.diagnostic.get(buf, { namespace = require("plantview.diagnostics").namespace() })
    assert.equals(1, #diags)
    assert.equals(2, diags[1].lnum) -- 0-based line index of "this is not plantuml"
    assert.equals("Syntax Error?", diags[1].message)
    local loc = vim.fn.getloclist(0)
    assert.equals(3, loc[1].lnum)
    -- The last good PDF is still there.
    assert.equals("%PDF", h.read(s.artifact):sub(1, 4))
  end)
end)
