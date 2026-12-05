local plantview = require("plantview")
local h = require("tests.helpers")

describe("commands", function()
  local root, messages, restore_notify

  before_each(function()
    h.reset({ compiler = { executable = h.fake }, compile = { debounce = 30 }, viewer = { command = function() end } })
    root = h.tmpdir("cmd proj")
    vim.fn.mkdir(root .. "/.git", "p")
    messages, restore_notify = h.capture_notify()
  end)

  after_each(function()
    restore_notify()
    h.reset()
    h.cleanup()
  end)

  local function last_message()
    return messages[#messages] and messages[#messages].msg or ""
  end

  it("defines every command", function()
    local cmds = vim.api.nvim_get_commands({})
    for _, name in ipairs({
      "PlantViewCompile",
      "PlantViewOpen",
      "PlantViewStop",
      "PlantViewClean",
      "PlantViewInfo",
      "PlantViewToggle",
    }) do
      assert.is_not_nil(cmds[name], name)
    end
  end)

  it("completes output formats", function()
    assert.same({ "pdf", "png", "svg", "txt", "utxt" }, vim.fn.getcompletion("PlantViewCompile ", "cmdline"))
    local p = vim.fn.getcompletion("PlantViewCompile p", "cmdline")
    table.sort(p)
    assert.same({ "pdf", "png" }, p)
    assert.same({ "utxt" }, vim.fn.getcompletion("PlantViewCompile u", "cmdline"))
  end)

  it(":PlantViewCompile compiles with an optional format", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    vim.cmd("PlantViewCompile")
    h.wait_status(buf, "success")
    assert.is_true(h.exists(root .. "/.plantview/a.pdf"))
    for _, f in ipairs({ "png", "svg", "txt", "utxt" }) do
      vim.cmd("PlantViewCompile " .. f)
      local s = h.wait_status(buf, "success")
      assert.equals(f, s.format)
      assert.is_true(h.exists(s.artifact))
    end
  end)

  it(":PlantViewCompile validates its argument", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    vim.cmd("PlantViewCompile jpeg")
    assert.truthy(last_message():find("invalid format 'jpeg'", 1, true))
    vim.cmd("PlantViewCompile pdf png")
    assert.truthy(last_message():find("invalid format 'pdf png'", 1, true))
    assert.equals("idle", plantview.status(buf).status)
  end)

  it("reports an error outside PlantUML buffers", function()
    h.edit(h.write(root .. "/notes.txt", "hi"))
    for _, cmd in ipairs({ "PlantViewCompile", "PlantViewOpen", "PlantViewStop", "PlantViewClean", "PlantViewToggle" }) do
      local before = #messages
      vim.cmd(cmd)
      assert.equals(before + 1, #messages, cmd)
      assert.truthy(last_message():find("not a PlantUML buffer", 1, true), cmd .. ": " .. last_message())
      assert.equals(vim.log.levels.ERROR, messages[#messages].level)
    end
  end)

  it(":PlantViewStop and :PlantViewToggle work", function()
    local buf = h.edit(h.write(root .. "/a.puml", "@startuml\n' FAKE_SLEEP 3\n@enduml\n"))
    vim.cmd("PlantViewCompile")
    h.wait_status(buf, "compiling")
    vim.cmd("PlantViewStop")
    assert.equals("cancelled", plantview.status(buf).status)
    assert.truthy(last_message():find("compilation stopped", 1, true))
    vim.cmd("PlantViewStop")
    assert.truthy(last_message():find("no compilation is running", 1, true))
    vim.cmd("PlantViewToggle")
    assert.is_false(plantview.status(buf).auto)
    assert.truthy(last_message():find("disabled", 1, true))
  end)

  it(":PlantViewClean and :PlantViewClean! remove artifacts", function()
    local a = h.edit(h.write(root .. "/a.puml", h.diagram))
    vim.cmd("PlantViewCompile")
    h.wait_status(a, "success")
    local b = h.edit(h.write(root .. "/sub/b.puml", h.diagram))
    vim.cmd("PlantViewCompile svg")
    h.wait_status(b, "success")
    vim.cmd("PlantViewClean")
    assert.is_false(h.exists(root .. "/.plantview/sub/b.svg"))
    assert.is_true(h.exists(root .. "/.plantview/a.pdf"))
    vim.cmd("PlantViewClean!")
    assert.is_false(h.exists(root .. "/.plantview"))
    assert.is_nil(plantview.status(a).artifact)
  end)

  it(":PlantViewOpen opens the artifact", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    vim.cmd("PlantViewCompile txt")
    h.wait_status(buf, "success")
    vim.cmd("PlantViewOpen")
    assert.is_not_nil(require("plantview.viewer.ascii").buffer(root .. "/.plantview/a.txt"))
  end)

  it(":PlantViewInfo shows compiler and buffer information", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    vim.cmd("PlantViewCompile")
    h.wait_status(buf, "success")
    vim.cmd("PlantViewInfo")
    local ibuf = vim.api.nvim_get_current_buf()
    assert.equals("plantview_info", vim.bo[ibuf].filetype)
    h.wait_for(function()
      local text = table.concat(vim.api.nvim_buf_get_lines(ibuf, 0, -1, false), "\n")
      return text:find("9.9.9", 1, true) ~= nil
    end)
    local text = table.concat(vim.api.nvim_buf_get_lines(ibuf, 0, -1, false), "\n")
    assert.truthy(text:find(h.fake, 1, true))
    assert.truthy(text:find("status            success", 1, true))
    assert.truthy(text:find(root .. "/.plantview/a.pdf", 1, true))
  end)

  it(":PlantViewInfo works outside PlantUML buffers", function()
    vim.cmd("enew")
    vim.cmd("PlantViewInfo")
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.truthy(text:find("not attached", 1, true))
  end)
end)
