-- "If we push a button, it asks the model to tell a joke": the joke streams into the
-- "joke" slot as it arrives, then shows as a notification.
return {
  id = "joke", name = "Tell a joke",
  when = { { on = "fact", type = "ui", match = { action = "press", id = "joke" } } },
  steps = {
    { id = "ask", ["do"] = "llm.ask", with = {
      system = "You are a friendly comedian. Keep it clean and short.",
      prompt = "Tell me a short joke.", into = "joke", temperature = 0.9 } },
    { id = "tell", ["do"] = "ui.notify", with = { text = "{{steps.ask.text}}" } },
  },
  on_error = { { id = "failed", ["do"] = "ui.notify", with = { text = "No joke today: {{error.message}}", level = "bad" } } },
  concurrency = "restart",
}
