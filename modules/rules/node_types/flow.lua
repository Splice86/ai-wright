return {
  title = "Flow", category = "Rule", width = 210, color = { 0.42, 0.36, 0.62 },
  description = "A flow: any trigger wired to when starts it, if it holds; steps run in chain order, each one's output read by the next; on_error runs when a step fails.",
  inputs = { { name = "when", kind = "trigger", multi = true }, { name = "if", kind = "bool" } },
  outputs = { { name = "steps", kind = "action" }, { name = "on_error", kind = "action" } },
  params = {
    { name = "id", type = "string", default = "" },
    { name = "name", type = "string", default = "" },
    { name = "description", type = "string", default = "" },
    { name = "enabled", type = "boolean", default = true },
    { name = "cooldown", type = "number", default = 0, min = 0, label = "cooldown (s)" },
    { name = "debounce", type = "number", default = 0, min = 0, label = "debounce (s)" },
    { name = "concurrency", type = "choice", choices = { "drop", "queue", "restart", "parallel" } },
    { name = "timeout", type = "number", default = 0, min = 0, label = "step timeout (s, 0: 60)" },
  },
}
