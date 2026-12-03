return {
  title = "Notify", category = "Output", color = { 0.58, 0.30, 0.34 },
  inputs = { { name = "go", kind = "flow" }, { name = "message", kind = "text" } },
  params = { { name = "channel", type = "choice", choices = { "email", "chat", "sms" } } },
}
