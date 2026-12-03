return {
  title = "Branch", category = "Logic", color = { 0.62, 0.46, 0.22 },
  inputs = { { name = "go", kind = "flow" }, { name = "value", kind = "number" } },
  outputs = { { name = "yes", kind = "flow" }, { name = "no", kind = "flow" } },
  params = { { name = "above", type = "number", default = 10 } },
}
