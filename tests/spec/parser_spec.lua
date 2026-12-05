local parser = require("plantview.diagnostics.parser")

local SRC = "/proj/bad.puml"

describe("diagnostics.parser", function()
  it("parses file-mode output with -stdrpt:1 (real PlantUML 1.2020.02 output)", function()
    local out = table.concat({
      "protocolVersion=1",
      "status=ERROR",
      "lineNumber=2",
      "label=Syntax Error?",
      "Error line 2 in file: /proj/bad.puml",
      "Some diagram description contains errors",
    }, "\n")
    local items = parser.parse(out, { source = SRC })
    assert.equals(1, #items)
    assert.equals(3, items[1].lnum) -- 0-based -> 1-based
    assert.equals("Syntax Error?", items[1].text)
    assert.is_nil(items[1].filename)
  end)

  it("parses file-mode output without the structured report", function()
    local items = parser.parse("Error line 0 in file: /proj/bad.puml\nSome diagram description contains errors", { source = SRC })
    assert.equals(1, #items)
    assert.equals(1, items[1].lnum)
    assert.equals("Syntax error", items[1].text)
  end)

  it("parses pipe-mode output", function()
    local out = "ERROR\n2\ncannot include nope.iuml\nSome diagram description contains errors"
    local items = parser.parse(out, { source = SRC })
    assert.equals(1, #items)
    assert.equals(3, items[1].lnum)
    assert.equals("cannot include nope.iuml", items[1].text)
  end)

  it("keeps errors located in included files", function()
    local out = "protocolVersion=1\nstatus=ERROR\nlineNumber=4\nlabel=Syntax Error?\nError line 4 in file: /proj/inc/common.iuml"
    local items = parser.parse(out, { source = SRC })
    assert.equals(1, #items)
    assert.equals("/proj/inc/common.iuml", items[1].filename)
    assert.equals(5, items[1].lnum)
    assert.equals("Syntax Error?", items[1].text)
  end)

  it("reports missing diagrams", function()
    local items = parser.parse("Warning: no image in /proj/x.puml\nNo diagram found", { source = SRC })
    assert.equals(1, #items)
    assert.is_nil(items[1].lnum)
    assert.truthy(items[1].text:find("No diagram found", 1, true))
  end)

  it("reports Java exceptions", function()
    local items = parser.parse('Exception in thread "main" java.lang.OutOfMemoryError: heap\n\tat x.y', { source = SRC })
    assert.equals(1, #items)
    assert.truthy(items[1].text:find("OutOfMemoryError", 1, true))
  end)

  it("returns nothing for unrelated output", function()
    assert.same({}, parser.parse("all good\n", { source = SRC }))
    assert.same({}, parser.parse("", { source = SRC }))
  end)

  it("is extensible", function()
    parser.register("custom", function(lines, _, emit)
      for _, l in ipairs(lines) do
        local n, msg = l:match("^CUSTOM (%d+): (.*)$")
        if n then
          emit({ lnum = tonumber(n), text = msg, type = "W", priority = 5 })
        end
      end
    end)
    local items = parser.parse("CUSTOM 7: hello", { source = SRC })
    parser.rules[#parser.rules] = nil
    assert.equals(1, #items)
    assert.equals(7, items[1].lnum) -- custom rules emit 1-based numbers directly
    assert.equals("W", items[1].type)
    assert.equals("custom", items[1].rule)
  end)

  it("survives a failing rule", function()
    parser.register("broken", function()
      error("boom")
    end, 1)
    local items = parser.parse("Error line 1 in file: /proj/bad.puml", { source = SRC })
    table.remove(parser.rules, 1)
    assert.equals(1, #items)
  end)
end)
