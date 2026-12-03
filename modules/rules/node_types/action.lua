return {
  title = "Action", category = "Actions", width = 220, color = { 0.24, 0.52, 0.44 },
  description = "Runs a named action (a command on the allow-list) with params (JSON), then the next one.",
  inputs = { { name = "run", kind = "action" } },
  outputs = { { name = "next", kind = "action" } },
  params = {
    { name = "action", type = "string", default = "" },
    { name = "params", type = "string", default = "", label = "params (JSON)" },
  },
}
