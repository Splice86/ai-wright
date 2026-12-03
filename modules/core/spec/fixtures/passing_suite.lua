-- Fixture for testrun_spec: a suite that passes, and says which thread it ran on.
return function(t)
  t.test("arithmetic still works", function() t.eq(1 + 1, 2) end)
  t.test("a logic suite sees no graphics module", function() t.eq(love and love.graphics, nil) end)
end
