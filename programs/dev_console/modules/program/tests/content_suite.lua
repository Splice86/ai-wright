-- Every content file loads, validates and makes sense together. This is the suite that
-- catches a typo in a data file before the program does, and it needs no window: a worker
-- thread has love.filesystem.
local Fs = require("modules.core.fs")
local Content = require("modules.core.content")
local ProgramContent = require("modules.program.content")
local Rules = require("modules.program.rules")

return function(t)
  t.test("every definition in modules/program/content is valid", function()
    local content, ok = ProgramContent.load(Fs.love())
    t.ok(ok, Content.format(content:errors()))
    t.ok(#content:ids("band") > 0, "no bands were found: is the content folder there?")
  end)

  t.test("the bands cover every value, lowest first, with one open-ended band", function()
    local bands = ProgramContent.bands((ProgramContent.load(Fs.love())))
    local open = 0
    for index, band in ipairs(bands) do
      if band.upto == nil then
        open = open + 1
        t.eq(index, #bands, "the band with no ceiling comes last")
      elseif index > 1 and bands[index - 1].upto then
        t.ok(band.upto > bands[index - 1].upto, band.label .. " must sit above the band before it")
      end
    end
    t.eq(open, 1)
    for value = 0, 12 do t.ok(Rules.label(value, bands) ~= "?", "no band holds " .. value) end
  end)

  t.test("a bad definition is reported with its file, and the rest still load", function()
    local content, ok = ProgramContent.load(Fs.memory({
      [ProgramContent.ROOT .. "/bands/good.lua"] = 'return { label = "good" }',
      [ProgramContent.ROOT .. "/bands/typo.lua"] = 'return { lable = "typo" }',
    }))
    t.eq(ok, false)
    t.eq(content:has("band", "good"), true)
    t.contains(Content.format(content:errors()), "bands/typo.lua")
  end)
end
