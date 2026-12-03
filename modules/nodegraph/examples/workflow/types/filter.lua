return {
  title = "Filter", category = "Transform", color = { 0.45, 0.36, 0.62 },
  inputs = { { name = "rows", kind = "rows" } },
  outputs = { { name = "kept", kind = "rows" }, { name = "dropped", kind = "rows" } },
  params = { { name = "where", type = "string", default = "price > 0" } },
}
