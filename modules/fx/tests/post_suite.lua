-- Canvases and shaders need a window: the picture is checked by screenshot (docs/FX.md, "Checking it").
-- Without one, this proves the modules load on a thread and can be made and released.
local Post = require("modules.fx.post")

return function(t)
  t.test("post and its bloom can be made and released without a window", function()
    local post = Post.new()
    t.ok(post.bloom)
    t.eq(post:freeze(), false, "nothing drawn yet")
    post:release()
  end)
end
