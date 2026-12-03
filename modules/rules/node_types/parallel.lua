return {
  title = "Parallel", category = "Steps", width = 190, color = { 0.30, 0.46, 0.56 },
  description = "Starts every step wired to branches together; when all have finished, the next step runs.",
  inputs = { { name = "run", kind = "action" } },
  outputs = { { name = "branches", kind = "action" }, { name = "next", kind = "action" } },
  params = {
    { name = "id", type = "string", default = "" },
    { name = "if", type = "string", default = "", label = "if (JSON condition)" },
    { name = "timeout", type = "number", default = 0, min = 0, label = "timeout (s)" },
  },
}
