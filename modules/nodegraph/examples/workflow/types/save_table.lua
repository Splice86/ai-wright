return {
  title = "Save table", category = "Output", color = { 0.58, 0.30, 0.34 },
  inputs = { { name = "go", kind = "flow" }, { name = "rows", kind = "rows" } },
  params = { { name = "table", type = "string", default = "prices" },
             { name = "mode", type = "choice", choices = { "append", "replace" } } },
}
