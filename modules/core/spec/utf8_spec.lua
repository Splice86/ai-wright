local utf8x = require("modules.core.utf8x")

return function(t)
  local e_acute = utf8x.char(0xE9)
  local cjk = utf8x.char(0x65E5)
  local dog = utf8x.char(0x1F436)
  local combining = utf8x.char(0x301)

  t.test("len counts codepoints, not bytes", function()
    t.eq(utf8x.len("hello"), 5)
    t.eq(utf8x.len("h" .. e_acute .. "llo"), 5)
    t.eq(utf8x.len(cjk .. cjk .. cjk), 3)
    t.eq(utf8x.len(dog), 1)
    t.eq(utf8x.len(""), 0)
  end)

  t.test("sub is codepoint based and clamped", function()
    local content = "a" .. e_acute .. "b" .. cjk
    t.eq(utf8x.len(content), 4)
    t.eq(utf8x.sub(content, 1, 1), "a")
    t.eq(utf8x.sub(content, 2, 2), e_acute)
    t.eq(utf8x.sub(content, 4, 4), cjk)
    t.eq(utf8x.sub(content, 1, 0), "")
    t.eq(utf8x.sub(content, 3, 99), "b" .. cjk)
  end)

  t.test("byte_index and caret_at_byte agree", function()
    local content = "a" .. e_acute .. "b"
    for caret = 0, utf8x.len(content) do
      local byte = utf8x.byte_index(content, caret)
      t.eq(utf8x.caret_at_byte(content, byte), caret)
    end
  end)

  t.test("char round-trips through the decoder", function()
    for _, cp in ipairs({ 0x41, 0xE9, 0x3B1, 0x65E5, 0x1F436, 0x10FFFF }) do
      local encoded = utf8x.char(cp)
      local decoded = utf8x.decode_at(encoded, 1)
      t.eq(decoded, cp)
    end
  end)

  t.test("a caret never lands inside a combining sequence", function()
    local content = "e" .. combining
    t.eq(utf8x.len(content), 2)
    t.eq(utf8x.left(content, 2), 0)
    t.eq(utf8x.right(content, 0), 2)
  end)

  t.test("word motion stops at word boundaries", function()
    t.eq(utf8x.word_left("hello world", 11), 6)
    t.eq(utf8x.word_right("hello world", 0), 5)
    t.eq(utf8x.word_left("hello   ", 8), 0)
    t.eq(utf8x.word_right("foo_bar-baz", 0), 7)
  end)

  t.test("malformed bytes are shown, not fatal", function()
    local broken = "a\255b"
    t.eq(utf8x.len(broken), 3)
    t.eq(utf8x.sub(broken, 2, 2), "\255")
    local cp = utf8x.decode_at(broken, 2)
    t.eq(cp, 255)
  end)

  t.test("codes iterates everything once", function()
    local content = "a" .. e_acute .. cjk .. dog
    local seen = {}
    for cp in utf8x.codes(content) do seen[#seen + 1] = cp end
    t.eq(#seen, 4)
    t.eq(seen[1], 97)
    t.eq(seen[4], 0x1F436)
  end)
end
