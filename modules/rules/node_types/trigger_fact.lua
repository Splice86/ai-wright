return {
  title = "When a fact arrives", category = "Triggers", width = 200, color = { 0.66, 0.44, 0.16 },
  description = "Fires on a fact fed in: its type, an MQTT topic pattern (+, #), and field matches (JSON).",
  outputs = { { name = "fire", kind = "trigger" } },
  params = {
    { name = "type", type = "string", default = "" },
    { name = "topic", type = "string", default = "" },
    { name = "match", type = "string", default = "", label = "match (JSON)" },
  },
}
