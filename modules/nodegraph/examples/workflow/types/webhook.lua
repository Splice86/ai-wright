return {
  title = "Webhook", category = "Triggers", color = { 0.26, 0.55, 0.45 },
  outputs = { { name = "hit", kind = "flow" }, { name = "body", kind = "text" } },
  params = { { name = "path", type = "string", default = "/hook" } },
}
