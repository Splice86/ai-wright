-- Tools, the agent loop, transcripts and conversations, with the program's real command and
-- event modules and no network at all.
local json = require("modules.core.json")
local Commands = require("modules.core.commands")
local Events = require("modules.core.events")
local Agent = require("modules.llm.agent")
local Conversation = require("modules.llm.conversation")
local Message = require("modules.llm.message")
local Tools = require("modules.llm.tools")
local Transcript = require("modules.llm.transcript")

--- A tiny program: gold and a bag, changed only through commands.
local function program()
  local state = { gold = 10, bag = {} }
  local commands = Commands.new({ state = state })
  commands:define("give_item", {
    validate = function(_, p) return type(p.item) == "string", "item must be a string" end,
    apply = function(s, p)
      for _ = 1, p.count or 1 do s.bag[#s.bag + 1] = p.item end
      return { bag = #s.bag }
    end,
  })
  commands:define("spend", { apply = function(s, p)
    if s.gold < p.amount then return nil, "not enough gold" end
    s.gold = s.gold - p.amount
    return { gold = s.gold }
  end })
  commands:define("delete_save", { apply = function(s) s.deleted = true end })
  local allow = {
    give_item = { description = "Give the player an item.", parameters = { type = "object", required = { "item" },
      properties = { item = { type = "string" }, count = { type = "integer", minimum = 1, maximum = 5 } } } },
    spend = { description = "Take gold from the player.", parameters = { type = "object", required = { "amount" },
      properties = { amount = { type = "integer", minimum = 1 } } } },
  }
  return state, commands, Tools.from_commands(commands, allow)
end

local function run(agent, client, frames)
  for _ = 1, frames or 20 do
    client:update()
    if agent:update(0.1) ~= "waiting" then break end
  end
  return agent:status()
end

return function(t)
  t.test("a tool checks its arguments and reports refusals as data", function()
    local _, _, tools = program()
    t.eq(table.concat(tools:names(), ","), "give_item,spend", "only the allow-list is exposed")
    t.eq(tools:has("delete_save"), false)
    local result, why = tools:call("give_item", { item = "potion", count = 9 })
    t.eq(result, nil); t.contains(why, "arguments.count: must be at most 5")
    result, why = tools:call("give_item", {})
    t.contains(why, "arguments.item: required")
    result, why = tools:call("spend", { amount = 999 })
    t.eq(result, nil); t.eq(why, "not enough gold")
    result, why = tools:call("fly", {})
    t.contains(why, "unknown tool")
    tools:add({ name = "broken", handler = function() error("boom") end })
    result, why = tools:call("broken", {})
    t.eq(result, nil); t.contains(why, "boom")
    t.eq(tools:call("spend", { amount = 3 }).gold, 7)
  end)

  t.test("the agent runs a tool through a real command, then answers", function()
    local state, commands, tools = program()
    local script = Transcript.new()
    script:reply({ Message.text("One moment."), Message.tool_call("c1", "give_item", { item = "potion", count = 2 }) })
    script:reply("Two potions, as promised.")
    local client = script:client()
    local heard, done = {}, nil
    local agent = Agent.new({ client = client, tools = tools, system = "You run a shop.",
      state = function() return { gold = state.gold } end,
      on_delta = function(delta) heard[#heard + 1] = delta.text end,
      on_done = function(result) done = result end })
    t.eq(agent:send("Two potions please."), true)
    t.eq(agent:send("And a sword."), false, "it is still working")
    t.eq(run(agent, client), "done")
    t.eq(#state.bag, 2, "the command really ran")
    t.eq(commands:last().source, "agent", "and was recorded as the agent's")
    t.eq(done.text, "Two potions, as promised.")
    t.eq(done.steps, 2); t.eq(done.tool_calls, 1)
    t.contains(table.concat(heard), "as promised")
    local first = client.requests[1]
    t.contains(Message.text_of(first.messages[1]), "You run a shop.")
    t.contains(Message.text_of(first.messages[1]), '"gold":10', "the state provider is in the prompt")
    t.eq(first.tools[1].name, "give_item")
    local second = client.requests[2]
    local result = second.messages[#second.messages].content[1]
    t.eq(result.type, "tool_result"); t.eq(result.result.bag, 2)
  end)

  t.test("a failed or refused tool call goes back to the model as an error, not a crash", function()
    local state, _, tools = program()
    local script = Transcript.new()
    script:reply({ Message.tool_call("c1", "spend", { amount = 500 }) })
    script:reply({ Message.tool_call("c2", "give_item", { item = "crown" }) })
    script:reply("I cannot do that.")
    local client = script:client()
    local agent = Agent.new({ client = client, tools = tools,
      approve = function(call) return call.arguments.item ~= "crown", "the crown is not for sale" end })
    agent:send("Buy everything.")
    t.eq(run(agent, client), "done")
    t.eq(state.gold, 10); t.eq(#state.bag, 0)
    local messages = agent:messages()
    t.eq(messages[3].content[1].is_error, true)
    t.eq(messages[3].content[1].result.error, "not enough gold")
    t.contains(messages[5].content[1].result.error, "the crown is not for sale")
  end)

  t.test("limits stop a model that never stops asking", function()
    local _, _, tools = program()
    local script = Transcript.new()
    for index = 1, 50 do script:reply({ Message.tool_call("c" .. index, "give_item", { item = "rock" }) }) end
    local client = script:client()
    local failure
    local agent = Agent.new({ client = client, tools = tools, limits = { steps = 3 }, on_error = function(err) failure = err end })
    agent:send("Go.")
    t.eq(run(agent, client, 100), "error")
    t.eq(failure.code, "step_limit")
    t.eq(#client.requests, 3, "three steps and no more")

    local capped = Agent.new({ client = Transcript.new():reply({
      Message.tool_call("a", "give_item", { item = "x" }), Message.tool_call("b", "give_item", { item = "y" }),
      Message.tool_call("c", "give_item", { item = "z" }) }):client(), tools = tools, limits = { tool_calls = 2 } })
    capped:send("Go.")
    for _ = 1, 5 do capped.client:update(); capped:update(0.1) end
    t.eq(capped:error().code, "tool_call_limit")

    local slow = { chat = function() return { done = false } end, update = function() end,
      cancel = function(_, handle) handle.cancelled = true return true end }
    local timed = Agent.new({ client = slow, limits = { seconds = 1 } })
    timed:send("Hello?")
    for _ = 1, 15 do timed:update(0.1) end
    t.eq(timed:error().code, "time_limit")
    t.eq(timed.handle, nil)
  end)

  t.test("a client error ends the turn with that error", function()
    local client = Transcript.new():fail("http_401", "bad key"):client()
    local agent = Agent.new({ client = client })
    agent:send("Hi.")
    t.eq(run(agent, client), "error")
    t.eq(agent:error().code, "http_401")
    t.eq(agent:send("Again?"), true, "an agent that failed can be spoken to again")
  end)

  t.test("facts on the event bus become observations in the next message", function()
    local bus = Events.new()
    local script = Transcript.new():reply("Noted."):reply("Still here.")
    local client = script:client()
    local agent = Agent.new({ client = client })
    agent:watch(bus, { "enemy_killed", "door_opened" }, function(name, payload)
      if name == "door_opened" then return nil end
      return "The party killed a " .. payload.kind .. "."
    end)
    bus:emit("enemy_killed", { kind = "ghoul" })
    bus:emit("door_opened", { id = 3 })
    bus:emit("gold_found", { amount = 5 })
    agent:send("What now?")
    run(agent, client)
    local sent = Message.text_of(client.requests[1].messages[1])
    t.contains(sent, "The party killed a ghoul.")
    t.eq(sent:find("door", 1, true), nil); t.eq(sent:find("gold", 1, true), nil)
    agent:unwatch()
    bus:emit("enemy_killed", { kind = "rat" })
    agent:send("And now?")
    run(agent, client)
    t.eq(Message.text_of(client.requests[2].messages[3]):find("rat", 1, true), nil, "unwatch stops the observations")
  end)

  t.test("the window drops whole turns and offers them for a summary", function()
    local script = Transcript.new()
    for index = 1, 6 do script:reply("answer " .. index) end
    local client = script:client()
    local dropped_count = 0
    local agent = Agent.new({ client = client, limits = { window = 4 },
      summarize = function(dropped) dropped_count = dropped_count + #dropped return "they talked " .. dropped_count end })
    for index = 1, 6 do agent:send("question " .. index); run(agent, client) end
    t.ok(#agent:messages() <= 5, "the history stays near the window, got " .. #agent:messages())
    t.eq(agent:messages()[1].role, "user", "the window starts at a turn boundary")
    t.ok(dropped_count > 0)
    t.contains(Message.text_of(client.requests[6].messages[1]), "they talked")
  end)

  t.test("a conversation saves, survives JSON, and carries on", function()
    local script = Transcript.new():reply("We have two rooms."):reply("Five gold a night.")
    local client = script:client()
    local persona = { name = "Marta", role = "innkeeper", style = "blunt", rules = { "Never give credit." } }
    local talk = Conversation.new({ client = client, persona = persona })
    local reply
    talk:say("Any rooms?", { on_reply = function(text) reply = text end })
    for _ = 1, 5 do client:update(); talk:update(0.1) end
    t.eq(reply, "We have two rooms.")
    local prompt = Message.text_of(client.requests[1].messages[1])
    t.contains(prompt, "You are Marta, innkeeper."); t.contains(prompt, "Never give credit.")
    local saved = json.decode(json.encode(talk:snapshot()))
    local later = Conversation.new({ client = client, persona = persona })
    t.eq(later:restore(saved), true)
    later:say("How much?", { on_reply = function(text) reply = text end })
    for _ = 1, 5 do client:update(); later:update(0.1) end
    t.eq(reply, "Five gold a night.")
    t.eq(#client.requests[2].messages, 4, "the system prompt, the saved exchange, and the new question")
    local ok, why = later:restore({ messages = { { role = "nobody", content = {} } } })
    t.eq(ok, false); t.contains(why, "nobody")
  end)

  t.test("a transcript records a session and replays it", function()
    local source = Transcript.new():reply("first"):reply({ Message.tool_call("c1", "give_item", { item = "x" }) })
    local recording = Transcript.new()
    local client = recording:record(source:client())
    local a, b = client:chat({ messages = {} }), client:chat({ messages = {} })
    client:update()
    t.eq(a.ok, true); t.eq(b.ok, true)
    local replay = Transcript.from_table(json.decode(json.encode(recording:to_table()))):client()
    local again = replay:chat({ messages = {} })
    replay:update()
    t.eq(again.text, "first")
    local past_end = Transcript.new():client()
    local handle = past_end:chat({ messages = {} })
    past_end:update()
    t.eq(handle.error.code, "transcript_end")
  end)
end
