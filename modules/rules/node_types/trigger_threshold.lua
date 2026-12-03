return {
  title = "When a value crosses", category = "Triggers", width = 200, color = { 0.66, 0.44, 0.16 },
  description = "Fires when a state value, or a field of matching facts, crosses a limit; re-arms past the hysteresis.",
  outputs = { { name = "fire", kind = "trigger" } },
  params = {
    { name = "value", type = "string", default = "", label = "state path" },
    { name = "type", type = "string", default = "" },
    { name = "topic", type = "string", default = "" },
    { name = "match", type = "string", default = "", label = "match (JSON)" },
    { name = "field", type = "string", default = "", label = "field (payload)" },
    { name = "direction", type = "choice", choices = { "above", "below" } },
    { name = "limit", type = "number", default = 0 },
    { name = "hysteresis", type = "number", default = 0, min = 0 },
  },
}
