return {
  title = "Compare", category = "Conditions", width = 190, color = { 0.27, 0.42, 0.66 },
  description = "Holds when a state value, or a field of the fact that fired the rule, compares true.",
  outputs = { { name = "ok", kind = "bool" } },
  params = {
    { name = "source", type = "choice", choices = { "state", "fact" } },
    { name = "path", type = "string", default = "" },
    { name = "op", type = "choice", choices = { "==", "~=", "<", "<=", ">", ">=", "in", "contains", "between", "exists" } },
    { name = "value", type = "string", default = "" },
  },
}
