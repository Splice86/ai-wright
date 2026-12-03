-- Fixture for testrun_spec: one pass, one failure, one skip.
return function(t)
  t.test("passes", function() t.ok(true) end)
  t.test("fails on purpose", function() t.eq("got", "wanted") end)
  t.test("skips on purpose", function() t.skip("fixture") end)
end
