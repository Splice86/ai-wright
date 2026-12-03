return {
  title = "HTTP get", category = "Data", color = { 0.27, 0.42, 0.66 },
  inputs = { { name = "go", kind = "flow" } },
  outputs = { { name = "done", kind = "flow" }, { name = "body", kind = "text" } },
  params = { { name = "url", type = "string", default = "" } },
}
