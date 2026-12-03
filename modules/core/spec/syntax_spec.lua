-- The highlighter is a pure function of one line. These tests care about the spans, not pixels:
-- a missing keyword is a missing colour, and a `.txt` that comes back highlighted is a lie.

local syntax = require("modules.core.syntax")

return function(t)
  local function has(spans, kind, text, line)
    for _, span in ipairs(spans) do
      if span.kind == kind then
        local piece = (line or ""):sub(span.from, span.to)
        if not text or piece == text then return true end
      end
    end
    return false
  end

  local function names(spans)
    local out = {}
    for _, span in ipairs(spans) do out[span.kind] = true end
    return out
  end

  t.test("Lua finds a keyword, a number and a comment", function()
    local highlight = syntax.for_path("init.lua")
    t.ok(highlight ~= nil)
    local spans = highlight("local x = 42 -- hi", 1)
    t.ok(has(spans, "keyword", "local", "local x = 42 -- hi"))
    t.ok(has(spans, "number", "42", "local x = 42 -- hi"))
    t.ok(has(spans, "comment", "-- hi", "local x = 42 -- hi"))
  end)

  t.test("C finds types, keywords and a preprocessor line", function()
    local highlight = syntax.for_path("main.c")
    local spans = highlight("int main(void) { return 0; }", 1)
    t.ok(has(spans, "type", "int", "int main(void) { return 0; }"))
    t.ok(has(spans, "keyword", "return", "int main(void) { return 0; }"))
    t.ok(has(spans, "number", "0", "int main(void) { return 0; }"))
    local preproc = highlight("#include <stdio.h>", 1)
    t.ok(has(preproc, "preproc", "#include <stdio.h>", "#include <stdio.h>"))
  end)

  t.test("TOML and JSON colour strings, numbers and literals", function()
    local toml = syntax.highlight("toml", 'name = "dave" # a comment', 1)
    t.ok(has(toml, "string", '"dave"', 'name = "dave" # a comment'))
    t.ok(has(toml, "comment", "# a comment", 'name = "dave" # a comment'))
    local json = syntax.highlight("json", '{"a": 1, "b": true}', 1)
    t.ok(names(json).string)
    t.ok(names(json).number)
    t.ok(names(json).literal)
  end)

  t.test("Markdown has headings and inline code", function()
    local heading = syntax.highlight("markdown", "## A heading", 1)
    t.ok(has(heading, "heading", "## A heading", "## A heading"))
    local code = syntax.highlight("markdown", "use `dave-run --serve`", 1)
    t.ok(has(code, "string", "`dave-run --serve`", "use `dave-run --serve`"))
  end)

  t.test("txt, unknown extensions and no extension are plain", function()
    t.eq(syntax.for_path("notes.txt"), nil)
    t.eq(syntax.for_path("README"), nil)
    t.eq(syntax.for_path("archive.unknown"), nil)
    t.eq(syntax.language_for_path("notes.txt"), nil)
  end)

  t.test("a language can be registered from the program", function()
    syntax.register("demolang", {
      extensions = { "demo" },
      keywords = { ["please"] = true },
    })
    local highlight = syntax.for_path("x.demo")
    t.ok(highlight ~= nil)
    local spans = highlight("please explain", 1)
    t.ok(has(spans, "keyword", "please", "please explain"))
  end)
end
