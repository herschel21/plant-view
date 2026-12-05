local debounce = require("plantview.watcher.debounce")

describe("watcher.debounce", function()
  it("runs once after the last trigger", function()
    local calls = 0
    local d = debounce.new(function()
      calls = calls + 1
    end)
    for _ = 1, 5 do
      d:trigger(50)
      vim.wait(10)
    end
    assert.is_true(d:pending())
    assert.equals(0, calls)
    vim.wait(200, function()
      return calls > 0
    end)
    vim.wait(100)
    assert.equals(1, calls)
    assert.is_false(d:pending())
    d:close()
  end)

  it("resets the delay on every trigger", function()
    local fired_at
    local start = vim.uv.hrtime()
    local d = debounce.new(function()
      fired_at = (vim.uv.hrtime() - start) / 1e6
    end)
    d:trigger(80)
    vim.wait(50)
    d:trigger(80)
    vim.wait(400, function()
      return fired_at ~= nil
    end)
    assert.truthy(fired_at >= 125, "fired too early: " .. tostring(fired_at))
    d:close()
  end)

  it("can be cancelled", function()
    local calls = 0
    local d = debounce.new(function()
      calls = calls + 1
    end)
    d:trigger(30)
    d:cancel()
    vim.wait(100)
    assert.equals(0, calls)
    d:close()
  end)

  it("ignores triggers after close and releases the timer", function()
    local calls = 0
    local d = debounce.new(function()
      calls = calls + 1
    end)
    d:trigger(20)
    d:close()
    d:trigger(20)
    vim.wait(80)
    assert.equals(0, calls)
    assert.is_true(d:is_closed())
  end)
end)
