return {
  title = "Step", category = "Steps", width = 230, color = { 0.24, 0.52, 0.44 },
  description = "Runs an action from the registry with its inputs (JSON, with {{steps.<id>.<field>}} templates), then the next step. Data wires show which earlier steps' outputs it reads.",
  inputs = { { name = "run", kind = "action" }, { name = "in", kind = "data", multi = true } },
  outputs = { { name = "next", kind = "action" }, { name = "out", kind = "data" } },
  params = {
    { name = "id", type = "string", default = "" },
    { name = "do", type = "string", default = "", label = "action" },
    { name = "with", type = "string", default = "", label = "with (JSON)" },
    { name = "if", type = "string", default = "", label = "if (JSON condition)" },
    { name = "timeout", type = "number", default = 0, min = 0, label = "timeout (s)" },
    { name = "continue", type = "boolean", default = false, label = "go on after a failure" },
  },
}
