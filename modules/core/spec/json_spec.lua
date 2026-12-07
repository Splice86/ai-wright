local json = require("modules.core.json")
local utf8x = require("modules.core.utf8x")

return function(t)
  t.test("round-trips an object with nested arrays", function()
    local value = {
      ok = true,
      count = 2,
      name = "ai-wright",
      steps = { { action = "click", target = "#save" }, { action = "type", text = "a" } },
      nothing = nil,
    }
    local decoded = json.decode(json.encode(value))
    t.eq(decoded.ok, true)
    t.eq(decoded.count, 2)
    t.eq(decoded.name, "ai-wright")
    t.eq(#decoded.steps, 2)
    t.eq(decoded.steps[2].text, "a")
  end)

  t.test("escapes strings and survives a round trip", function()
    local value = 'a "quote", a \\ backslash, a\nnewline, a\ttab'
    t.eq(json.decode(json.encode(value)), value)
  end)

  t.test("passes UTF-8 through unchanged", function()
    local value = utf8x.char(0x65E5) .. utf8x.char(0x672C)
    t.eq(json.decode(json.encode(value)), value)
  end)

  t.test("encodes objects deterministically", function()
    local one = json.encode({ b = 1, a = 2 })
    local two = json.encode({ a = 2, b = 1 })
    t.eq(one, two)
    t.contains(one, '"a":2')
  end)

  t.test("distinguishes an empty array from an empty object", function()
    t.eq(json.encode({}), "[]")
  end)

  t.test("rejects malformed input with a message", function()
    local ok, err = pcall(json.decode, '{"a": }')
    t.ok(not ok)
    t.contains(tostring(err), "json:")
  end)

  t.test("decodes unicode escapes", function()
    local decoded = json.decode('"\\u65e5\\u672c"')
    t.eq(decoded, utf8x.char(0x65E5) .. utf8x.char(0x672C))
  end)

  t.test("round-trips numbers", function()
    local decoded = json.decode('[0,-1,3.5,1e3]')
    t.eq(decoded[1], 0)
    t.eq(decoded[2], -1)
    t.eq(decoded[3], 3.5)
    t.eq(decoded[4], 1000)
  end)

  t.test("an empty table can be written as an object, and an empty object round-trips", function()
    t.eq(json.encode({}), "[]")
    t.eq(json.encode(json.object()), "{}")
    t.eq(json.encode(json.array()), "[]")
    t.eq(json.encode({ properties = json.object({}), required = json.array({}) }), '{"properties":{},"required":[]}')
    t.eq(json.encode(json.decode('{"a":{},"b":[]}')), '{"a":{},"b":[]}')
    t.eq(json.encode(json.object({ "x" })), '{"1":"x"}', "an object mark wins over an array shape")
    t.eq(json.encode({ [1] = "a", [3] = "c" }), '{"1":"a","3":"c"}', "a sparse numeric table keeps its values")
  end)

  t.test("decodes every RFC 8259 number form", function()
    t.eq(json.decode("0"), 0)
    t.eq(json.decode("-0.5"), -0.5)
    t.eq(json.decode("12.25e2"), 1225)
    t.eq(json.decode("1E-2"), 0.01)
    t.eq(json.decode("[3e+1]")[1], 30)
  end)

  t.test("rejects lenient numbers and unknown escapes with a clear error", function()
    local cases = {
      [".5"] = "expected a digit", ["5."] = "after .", ["-"] = "expected a digit",
      ["01"] = "leading zero", ["1e"] = "exponent", ["+1"] = "expected a digit",
      ['"\\q"'] = "unknown escape \\q", ['"\\u12"'] = "bad unicode escape",
      ['"\\u 12a"'] = "bad unicode escape", ["0x10"] = "trailing data",
    }
    for text, wanted in pairs(cases) do
      local ok, err = pcall(json.decode, text)
      t.eq(ok, false, text)
      t.contains(tostring(err), wanted)
    end
  end)

  -- `[1,null,3]` must not decode as { 1, 3 }, dropping the null and moving 3 to index 2.
  t.test("null inside an array keeps its place as json.null and is written back as null", function()
    local list = json.decode("[1,null,3]")
    t.eq(#list, 3); t.eq(list[1], 1); t.eq(list[2], json.null); t.eq(list[3], 3)
    t.eq(json.encode(list), "[1,null,3]")
    local nested = json.decode('{"a":[null,{"b":null}],"c":null}')
    t.eq(nested.a[1], json.null)
    t.eq(nested.a[2].b, nil, "a null member is absent")
    t.eq(nested.c, nil)
    t.eq(json.decode("null"), nil)
    t.eq(json.encode(json.null), "null")
    t.eq(tostring(json.null), "json.null")
  end)

  -- { [1] = "a", ["1"] = "b" } must not write the key "1" twice.
  t.test("a table whose keys would read the same as text is refused", function()
    local ok, err = pcall(json.encode, { [1] = "a", ["1"] = "b" })
    t.eq(ok, false)
    t.contains(tostring(err), "would both be written")
    t.eq(json.encode({ [2] = "a", ["1"] = "b" }), '{"1":"b","2":"a"}', "distinct keys are still fine")
  end)
end
