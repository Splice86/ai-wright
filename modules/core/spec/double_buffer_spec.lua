local DoubleBuffer = require("modules.core.double_buffer")

return function(t)
  t.test("write/read separated until swap", function()
    local buf = DoubleBuffer.new({ 0, 0 }, { 0, 0 })
    local read, write = buf:buffers()
    t.eq(read, buf:read())
    write[1] = 9
    t.eq(read[1], 0)
    buf:swap()
    t.eq(buf:read()[1], 9)
    t.eq(buf:stats().swaps, 1)
  end)

  t.test("factory creates fresh buffers", function()
    local n = 0
    local buf = DoubleBuffer.new(function() n = n + 1; return { n } end)
    t.eq(buf:read()[1], 1)
    t.eq(buf:write()[1], 2)
  end)
end
