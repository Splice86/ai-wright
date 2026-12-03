return {
  title = "When a value changes", category = "Triggers", width = 200, color = { 0.66, 0.44, 0.16 },
  description = "Fires when a state value, or a field of matching facts, changes; optionally from or to a value.",
  outputs = { { name = "fire", kind = "trigger" } },
  params = {
    { name = "value", type = "string", default = "", label = "state path" },
    { name = "type", type = "string", default = "" },
    { name = "topic", type = "string", default = "" },
    { name = "match", type = "string", default = "", label = "match (JSON)" },
    { name = "field", type = "string", default = "", label = "field (payload)" },
    { name = "from", type = "string", default = "" },
    { name = "to", type = "string", default = "" },
  },
}
