-- modules/llm is built on modules/web. Without it, requiring llm's HTTP pieces fails with a
-- message that says what to copy, not a bare "module not found"; with it, a streamed chat
-- runs through modules.web.http on a worker thread.
return function(t)
  t.test("without modules/web, llm says to copy it", function()
    local loaders = package.loaders or package.searchers
    local saved_loaders, saved_loaded = {}, {}
    for i, loader in ipairs(loaders) do saved_loaders[i] = loader end
    for name in pairs(package.loaded) do
      if name:match("^modules%.web") or name:match("^modules%.llm%.transport$") or name:match("^modules%.llm%.client$") then
        saved_loaded[name] = package.loaded[name]
        package.loaded[name] = nil
      end
    end
    -- Hide every modules.web file from every loader.
    for i, loader in ipairs(saved_loaders) do
      loaders[i] = function(name)
        if name:match("^modules%.web") then return "\n\tno file for " .. name .. " (hidden by this test)" end
        return loader(name)
      end
    end
    local ok_transport, transport_error = pcall(require, "modules.llm.transport")
    package.loaded["modules.llm.transport"] = nil
    local ok_client, client_error = pcall(require, "modules.llm.client")
    for i, loader in ipairs(saved_loaders) do loaders[i] = loader end
    package.loaded["modules.llm.transport"], package.loaded["modules.llm.client"] = nil, nil
    for name, module in pairs(saved_loaded) do package.loaded[name] = module end

    t.eq(ok_transport, false)
    t.contains(tostring(transport_error), "modules.llm needs modules.web")
    t.contains(tostring(transport_error), "copy modules/web")
    t.eq(ok_client, false)
    t.contains(tostring(client_error), "modules.llm needs modules.web")
    t.ok(require("modules.llm.transport").fake, "and with it back, llm loads")
  end)

  t.test("a streamed chat goes through modules.web on a worker thread to a local server", function()
    local found, socket = pcall(require, "socket")
    if not found then return t.skip("no LuaSocket") end
    local Jobs = require("modules.core.jobs")
    local Client = require("modules.llm.client")
    local Message = require("modules.llm.message")
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local listener = assert(socket.bind("127.0.0.1", 0))
    listener:settimeout(0)
    local _, port = listener:getsockname()
    local client = Client.new({ jobs = jobs, retries = 0,
      provider = { id = "local", dialect = "openai", base_url = "http://127.0.0.1:" .. port .. "/v1", model = "m" } })
    local text = ""
    local handle = client:chat({ messages = { Message.user("hi") }, stream = true,
      on_delta = function(delta) if delta.type == "text" then text = text .. delta.text end end })
    local deadline = socket.gettime() + 3
    local peer
    while not peer and socket.gettime() < deadline do
      client:update()
      peer = listener:accept()
      socket.sleep(0.002)
    end
    t.ok(peer, "the request reached the server")
    peer:settimeout(2)
    while true do
      local line = peer:receive("*l")
      if not line or line == "" then break end
    end
    peer:send("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n")
    local function event(piece)
      return 'data: {"choices":[{"index":0,"delta":{"content":"' .. piece .. '"}}]}\n\n'
    end
    peer:send(event("Red, "))
    while text == "" and socket.gettime() < deadline do client:update(); socket.sleep(0.002) end
    t.eq(text, "Red, ", "the first words arrived while the reply was still open")
    peer:send(event("blue.") .. "data: [DONE]\n\n")
    peer:close()
    while not handle.done and socket.gettime() < deadline do client:update(); socket.sleep(0.002) end
    listener:close()
    t.eq(handle.ok, true, handle.error and handle.error.message)
    t.eq(text, "Red, blue.")
    jobs:shutdown()
  end)
end
