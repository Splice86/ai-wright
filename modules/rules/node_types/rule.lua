return {
  title = "Rule", category = "Rule", width = 200, color = { 0.42, 0.36, 0.62 },
  description = "The rule: any trigger wired to when fires it, if it holds, then runs the actions in order.",
  inputs = { { name = "when", kind = "trigger", multi = true }, { name = "if", kind = "bool" } },
  outputs = { { name = "then", kind = "action" } },
  params = {
    { name = "id", type = "string", default = "" },
    { name = "name", type = "string", default = "" },
    { name = "description", type = "string", default = "" },
    { name = "enabled", type = "boolean", default = true },
    { name = "cooldown", type = "number", default = 0, min = 0, label = "cooldown (s)" },
    { name = "debounce", type = "number", default = 0, min = 0, label = "debounce (s)" },
  },
}
