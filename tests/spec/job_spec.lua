local job = require("plantview.compiler.job")
local h = require("tests.helpers")

describe("compiler.job", function()
  after_each(h.cleanup)

  it("captures stdout, stderr and the exit code", function()
    local res
    job.run({ "sh", "-c", "echo out; echo err >&2; exit 3" }, {}, function(r)
      res = r
    end)
    h.wait_for(function()
      return res
    end)
    assert.equals("exit", res.reason)
    assert.equals(3, res.code)
    assert.equals("out\n", res.stdout)
    assert.equals("err\n", res.stderr)
  end)

  it("writes stdin and runs in the requested cwd", function()
    local dir = h.tmpdir("with space")
    local res
    job.run({ "sh", "-c", "cat; pwd" }, { stdin = "hello\n", cwd = dir }, function(r)
      res = r
    end)
    h.wait_for(function()
      return res
    end)
    assert.equals("hello\n" .. dir .. "\n", res.stdout)
  end)

  it("reports spawn errors asynchronously", function()
    local res
    local called_sync = true
    job.run({ "/nonexistent/plantuml" }, {}, function(r)
      res = r
    end)
    called_sync = res ~= nil
    h.wait_for(function()
      return res
    end)
    assert.is_false(called_sync)
    assert.equals("spawn_error", res.reason)
    assert.truthy(res.error)
  end)

  it("times out", function()
    local res
    job.run({ "sleep", "10" }, { timeout = 100 }, function(r)
      res = r
    end)
    h.wait_for(function()
      return res
    end, 5000)
    assert.equals("timeout", res.reason)
  end)

  it("cancels and kills the whole process group", function()
    local dir = h.tmpdir()
    local marker = dir .. "/marker"
    local res
    -- The shell does not exec: the sleeping subshell is a separate process.
    local j = job.run({ "sh", "-c", "(sleep 1; echo late > '" .. marker .. "') & wait" }, {}, function(r)
      res = r
    end)
    vim.wait(100)
    assert.is_true(j:cancel())
    h.wait_for(function()
      return res
    end)
    assert.equals("cancelled", res.reason)
    assert.is_false(j:cancel(), "cancelling a finished job is a no-op")
    vim.wait(1500)
    assert.is_false(h.exists(marker), "child process survived cancellation")
  end)
end)
