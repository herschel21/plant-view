local config = require("plantview.config")

describe("config", function()
  after_each(function()
    config.reset()
  end)

  it("provides the documented defaults", function()
    local c = config.resolve(nil)
    assert.is_true(c.auto_compile)
    assert.equals("pdf", c.compile.format)
    assert.equals(1000, c.compile.debounce)
    assert.is_true(c.compile.on_save)
    assert.equals(30000, c.compile.timeout)
    assert.equals(".plantview", c.output.directory)
    assert.is_false(c.output.clean_on_exit)
    assert.equals("executable", c.compiler.backend)
    assert.equals("plantuml", c.compiler.executable)
    assert.same({}, c.compiler.args)
    assert.is_false(c.viewer.auto_open)
    assert.is_nil(c.viewer.command)
    assert.is_true(c.diagnostics.enabled)
    assert.is_true(c.diagnostics.location_list)
    assert.is_true(c.diagnostics.notify)
  end)

  it("merges nested options without touching siblings", function()
    local c = config.setup({ compile = { format = "svg" } })
    assert.equals("svg", c.compile.format)
    assert.equals(1000, c.compile.debounce)
    assert.is_true(c.auto_compile)
  end)

  it("replaces lists instead of merging them index-wise", function()
    local c = config.setup({ output = { root_markers = { "foo" } }, compiler = { args = { "-charset", "UTF-8" } } })
    assert.same({ "foo" }, c.output.root_markers)
    assert.same({ "-charset", "UTF-8" }, c.compiler.args)
  end)

  it("does not let later setup() calls accumulate", function()
    config.setup({ compile = { format = "png" } })
    local c = config.setup({ auto_compile = false })
    assert.equals("pdf", c.compile.format)
  end)

  it("accepts every supported viewer.command form", function()
    assert.is_not_nil(config.resolve({ viewer = { command = "zathura" } }))
    assert.is_not_nil(config.resolve({ viewer = { command = { "zathura", "--fork" } } }))
    assert.is_not_nil(config.resolve({ viewer = { command = function() end } }))
  end)

  local invalid = {
    { { compile = { format = "jpg" } }, "compile.format: expected one of" },
    { { compile = { debounce = -1 } }, "compile.debounce" },
    { { compile = { debounce = 1.5 } }, "compile.debounce" },
    { { compile = { timeout = 0 } }, "compile.timeout" },
    { { auto_compile = "yes" }, "auto_compile: expected boolean" },
    { { output = { directory = "" } }, "output.directory" },
    { { compiler = { backend = "docker" } }, "compiler.backend" },
    { { compiler = { args = "-v" } }, "compiler.args: expected list of strings" },
    { { compiler = { args = { 1 } } }, "compiler.args" },
    { { viewer = { command = {} } }, "viewer.command" },
    { { viewer = { command = 42 } }, "viewer.command" },
    { { compile = "fast" }, "compile: expected table" },
    { { unknown_key = true }, "unknown_key: unknown option" },
    { { compile = { formatt = "pdf" } }, "compile.formatt: unknown option" },
  }

  for _, case in ipairs(invalid) do
    it("rejects " .. vim.inspect(case[1], { newline = " ", indent = "" }), function()
      local ok, err = pcall(config.setup, case[1])
      assert.is_false(ok)
      assert.truthy(err:find(case[2], 1, true), err)
    end)
  end

  it("reports every invalid option at once", function()
    local _, errors = config.resolve({ auto_compile = 1, compile = { format = "x" } })
    assert.equals(2, #errors)
  end)

  it("rejects a non-table argument", function()
    assert.is_false(pcall(config.setup, "pdf"))
  end)

  it("keeps the previous configuration when validation fails", function()
    config.setup({ compile = { format = "png" } })
    pcall(config.setup, { compile = { format = "bogus" } })
    assert.equals("png", config.get().compile.format)
  end)
end)
