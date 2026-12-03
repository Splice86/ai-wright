return {
  title = "Time of day", category = "Conditions", width = 190, color = { 0.27, 0.42, 0.66 },
  description = "Holds between two times (after > before crosses midnight) and on the listed days.",
  outputs = { { name = "ok", kind = "bool" } },
  params = {
    { name = "after", type = "string", default = "", label = "after (HH:MM)" },
    { name = "before", type = "string", default = "", label = "before (HH:MM)" },
    { name = "days", type = "string", default = "", label = "days (mon,fri)" },
  },
}
