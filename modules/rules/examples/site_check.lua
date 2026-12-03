-- "When I push the button, wake up and check whether the site is clear": take a
-- picture with the site camera, ask a model that can see, show the answer.
-- A flow is a rule with steps: plain data. To use the external agent instead of the model in
-- the program, change "llm.ask" to "agent.ask" (the same inputs and outputs).
return {
  id = "site", name = "Is the site clear?",
  when = { { on = "fact", type = "ui", match = { action = "press", id = "site" } } },
  steps = {
    { id = "snap", ["do"] = "camera.snapshot", with = { camera = "site", width = 640 } },
    { id = "ask", ["do"] = "llm.ask", with = {
      prompt = "Is the site clear? Answer yes or no, then one sentence.",
      image = "{{steps.snap.image}}", into = "site" } },
    { id = "show", ["do"] = "ui.show", with = { slot = "site", text = "{{steps.ask.text}}",
      image = "{{steps.snap.image}}", status = "done" } },
    { id = "tell", ["do"] = "ui.notify", with = { text = "{{steps.ask.text}}" } },
  },
  on_error = {
    { id = "failed", ["do"] = "ui.notify", with = { text = "Site check failed: {{error.message}}", level = "bad" } },
  },
  timeout = 60,
}
