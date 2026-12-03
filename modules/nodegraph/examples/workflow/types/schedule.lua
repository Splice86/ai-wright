return {
  title = "Schedule", category = "Triggers", color = { 0.26, 0.55, 0.45 },
  outputs = { { name = "tick", kind = "flow" } },
  params = { { name = "every", type = "number", default = 3600, min = 1 } },
}
