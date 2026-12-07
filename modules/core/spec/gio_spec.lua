-- modules.core.gio: GVariants built and read back, and the checks that keep a bad value out of
-- GLib. No bus is touched and no callback is made, so the compiler that `gio.load` turns off is
-- turned back on for the specs that follow.
return function(t)
  if not (jit and (jit.os == "Linux" or jit.os == "BSD")) then
    t.test("GIO through FFI", function() t.skip("Linux and the BSDs only") end)
    return
  end
  local gio = require("modules.core.gio")
  local ok, why = gio.load()
  jit.on()
  if not ok then
    t.test("GIO through FFI", function() t.skip(why) end)
    return
  end

  local function round(signature, value)
    local variant = gio.variant(signature, value)
    local kind, back = gio.type_of(variant), gio.unpack(variant)
    gio.drop(variant)
    return back, kind
  end

  t.test("basic types come back as they went in", function()
    t.eq(round("b", true), true)
    t.eq(round("i", -2147483648), -2147483648)
    t.eq(round("u", 4294967295), 4294967295)
    t.eq(round("n", -3), -3)
    t.eq(round("d", 0.25), 0.25)
    t.eq(round("s", "h\195\169llo"), "h\195\169llo")
    t.eq(round("o", "/a/b"), "/a/b")
    t.eq(round("ay", "\0\1\2"), "\0\1\2")
    t.eq(round("ay", ""), "")
  end)

  t.test("containers: tuples, arrays, dictionaries, variants", function()
    local back, kind = round("(u(ia{sv}av))", { 7, { 0, { label = gio.variant("s", "Open") },
      { gio.variant("(ia{sv}av)", { 1, {}, {} }) } } })
    t.eq(kind, "(u(ia{sv}av))")
    t.eq(back[1], 7)
    t.eq(back[2][2].label, "Open")
    t.eq(back[2][3][1][1], 1)
    t.eq(#round("a(so)", {}), 0)
    t.eq(round("(siiva{sv})", { "x", 1, 2, gio.variant("(so)", { "", "/n" }), {} })[4][2], "/n")
    t.eq(round("a{ss}", { toolkit = "ai-wright" }).toolkit, "ai-wright")
  end)

  t.test("a value that does not fit is refused before GLib sees it", function()
    t.ok(not pcall(gio.variant, "i", 2147483648))
    t.ok(not pcall(gio.variant, "i", 1.5))
    t.ok(not pcall(gio.variant, "u", -1))
    t.ok(not pcall(gio.variant, "s", "bad \255"))
    t.ok(not pcall(gio.variant, "s", "a\0b"))
    t.ok(not pcall(gio.variant, "o", "not/a/path"))
    t.ok(not pcall(gio.variant, "(ss)", { "one" }))
    t.ok(not pcall(gio.variant, "ss", "x"))
    t.ok(not pcall(gio.variant, "z", 1))
    t.ok(not gio.valid_string("\237\160\128"), "a surrogate")
  end)

  t.test("a dictionary with a NaN key, which any bus peer may send, unpacks without it", function()
    local ffi = require("ffi")
    local glib = ffi.load("libglib-2.0.so.0")
    local entry = glib.g_variant_new_dict_entry(gio.variant("d", 1), gio.variant("s", "x"))
    local nan = glib.g_variant_new_dict_entry(glib.g_variant_new_double(0 / 0), gio.variant("s", "y"))
    local array = ffi.new("GVariant *[2]", entry, nan)
    local kind = glib.g_variant_type_new("{ds}")
    local variant = glib.g_variant_new_array(kind, array, 2)
    local back = gio.unpack(variant)
    gio.drop(variant)
    glib.g_variant_type_free(kind)
    t.eq(back[1], "x")
    local count = 0
    for _ in pairs(back) do count = count + 1 end
    t.eq(count, 1)
  end)

  t.test("a container with one bad member raises, and building goes on working", function()
    t.ok(not pcall(gio.variant, "(ss)", { "fine", "a\0b" }))
    t.ok(not pcall(gio.variant, "as", { "fine", 3 }))
    t.ok(not pcall(gio.variant, "a{ss}", { a = "fine", b = "bad \255" }))
    t.eq(round("(ss)", { "a", "b" })[2], "b")
  end)

  t.test("introspection XML gives the interfaces by name; a bad document raises", function()
    local found = gio.interfaces('<node><interface name="org.example.A"/><interface name="org.example.B"/></node>')
    t.ok(found["org.example.A"] and found["org.example.B"])
    t.ok(not pcall(gio.interfaces, "<nonsense"))
  end)
end
