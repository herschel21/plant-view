local plantview = require("plantview")
local viewer = require("plantview.viewer")
local ascii = require("plantview.viewer.ascii")
local h = require("tests.helpers")

describe("viewer", function()
  local root, opened, restore_notify, messages

  before_each(function()
    opened = {}
    h.reset({
      compiler = { executable = h.fake },
      compile = { debounce = 30 },
      viewer = {
        command = function(file, format)
          opened[#opened + 1] = { file = file, format = format }
        end,
      },
    })
    root = h.tmpdir("viewer proj")
    vim.fn.mkdir(root .. "/.git", "p")
    messages, restore_notify = h.capture_notify()
  end)

  after_each(function()
    restore_notify()
    h.reset()
    h.cleanup()
  end)

  it("builds external viewer commands", function()
    assert.same({ "zathura", "/a b.pdf" }, viewer.build_command("/a b.pdf", "zathura"))
    assert.same({ "feh", "-x", "/a.png" }, viewer.build_command("/a.png", { "feh", "-x" }))
    if vim.fn.executable("xdg-open") == 1 and vim.fn.has("mac") == 0 then
      assert.same({ "xdg-open", "/a.svg" }, viewer.build_command("/a.svg", nil))
    end
  end)

  it("compiles first and then opens when no artifact exists", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    local ok, msg = plantview.open({ bufnr = buf })
    assert.is_true(ok)
    assert.truthy(msg:find("compiling", 1, true))
    h.wait_for(function()
      return #opened == 1
    end)
    assert.equals(root .. "/.plantview/a.pdf", opened[1].file)
    assert.equals("pdf", opened[1].format)
  end)

  it("opens an existing artifact immediately", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    plantview.compile({ bufnr = buf, format = "png" })
    h.wait_status(buf, "success")
    plantview.open({ bufnr = buf })
    assert.equals(1, #opened)
    assert.equals("png", opened[1].format)
  end)

  it("never opens automatically unless configured", function()
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    h.set_lines(buf, h.diagram .. "' x")
    h.wait_status(buf, "success")
    assert.equals(0, #opened)
  end)

  it("opens once automatically with auto_open", function()
    local cfg = vim.deepcopy(require("plantview.config").get())
    cfg.viewer.auto_open = true
    plantview.setup(cfg)
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    h.set_lines(buf, h.diagram .. "' x")
    h.wait_status(buf, "success")
    h.set_lines(buf, h.diagram .. "' y")
    h.wait_status(buf, "pending")
    h.wait_status(buf, "success")
    assert.equals(1, #opened)
  end)

  it("shows ASCII output in a scratch buffer and refreshes it", function()
    local src = h.edit(h.write(root .. "/a.puml", "@startuml\nfirst -> version\n@enduml\n"))
    plantview.compile({ bufnr = src, format = "txt" })
    local s = h.wait_status(src, "success")
    assert.equals(root .. "/.plantview/a.txt", s.artifact)
    local wins = #vim.api.nvim_tabpage_list_wins(0)
    plantview.open({ bufnr = src })
    assert.equals(0, #opened, "text formats must not use the external viewer")
    assert.equals(wins + 1, #vim.api.nvim_tabpage_list_wins(0))
    local pbuf = assert(ascii.buffer(s.artifact))
    assert.equals("nofile", vim.bo[pbuf].buftype)
    assert.is_false(vim.bo[pbuf].modifiable)
    local text = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
    assert.truthy(text:find("first -> version", 1, true))
    -- Focus stays in the source window.
    assert.equals(src, vim.api.nvim_get_current_buf())

    h.set_lines(src, "@startuml\nsecond -> version\n@enduml")
    h.wait_status(src, "pending")
    h.wait_status(src, "success")
    text = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
    assert.truthy(text:find("second -> version", 1, true))

    -- Opening again reuses the window.
    plantview.open({ bufnr = src })
    assert.equals(wins + 1, #vim.api.nvim_tabpage_list_wins(0))
  end)

  it("wipes the preview buffer when its window closes", function()
    local src = h.edit(h.write(root .. "/a.puml", h.diagram))
    plantview.compile({ bufnr = src, format = "utxt" })
    local s = h.wait_status(src, "success")
    assert.equals(root .. "/.plantview/a.utxt.txt", s.artifact)
    plantview.open({ bufnr = src })
    local pbuf = ascii.buffer(s.artifact)
    vim.api.nvim_win_close(vim.fn.bufwinid(pbuf), true)
    assert.is_false(vim.api.nvim_buf_is_valid(pbuf))
    assert.is_nil(ascii.buffer(s.artifact))
  end)

  it("reports viewer failures", function()
    local cfg = vim.deepcopy(require("plantview.config").get())
    cfg.viewer.command = { "sh", "-c", "exit 3", "viewer" }
    plantview.setup(cfg)
    local buf = h.edit(h.write(root .. "/a.puml", h.diagram))
    plantview.compile({ bufnr = buf })
    h.wait_status(buf, "success")
    plantview.open({ bufnr = buf })
    h.wait_for(function()
      for _, m in ipairs(messages) do
        if m.msg:find("exited with code 3", 1, true) then
          return true
        end
      end
    end)
  end)
end)
