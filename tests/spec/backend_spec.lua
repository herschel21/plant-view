local backend = require("plantview.compiler.backend")

describe("compiler.backend", function()
  it("knows every supported format", function()
    assert.same({ "pdf", "png", "svg", "txt", "utxt" }, backend.order)
    assert.equals("-tpdf", backend.get("pdf").flag)
    assert.equals("-tpng", backend.get("png").flag)
    assert.equals("-tsvg", backend.get("svg").flag)
    assert.equals("-txt", backend.get("txt").flag)
    assert.equals("-utxt", backend.get("utxt").flag)
    assert.is_true(backend.get("txt").text)
    assert.is_false(backend.get("pdf").text)
    assert.is_false(backend.is_valid("jpg"))
  end)

  it("builds file-mode argv with user args before PlantView's", function()
    local argv = backend.build_args({
      executable = "/usr/bin/plantuml",
      args = { "-charset", "UTF-8" },
      format = "png",
      source = "/p/my file.puml",
      output_dir = "/p/.plantview/tmp dir",
    })
    assert.same({
      "/usr/bin/plantuml",
      "-charset",
      "UTF-8",
      "-stdrpt:1",
      "-tpng",
      "-o",
      "/p/.plantview/tmp dir",
      "/p/my file.puml",
    }, argv)
  end)

  it("builds pipe-mode argv", function()
    local argv = backend.build_args({ executable = "plantuml", args = {}, format = "txt", pipe = true })
    assert.same({ "plantuml", "-stdrpt:1", "-charset", "UTF-8", "-txt", "-pipe" }, argv)
  end)

  it("never splits or quotes user-controlled strings", function()
    local evil = "a.puml; rm -rf ~"
    local argv = backend.build_args({ executable = "plantuml", format = "svg", source = evil, output_dir = "$(x)" })
    assert.equals(evil, argv[#argv])
    assert.equals("$(x)", argv[#argv - 1])
  end)

  it("rejects unknown formats", function()
    assert.has_error(function()
      backend.build_args({ executable = "plantuml", format = "gif", source = "a", output_dir = "b" })
    end)
  end)
end)
