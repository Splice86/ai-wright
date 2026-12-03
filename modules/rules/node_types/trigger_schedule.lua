return {
  title = "On a schedule", category = "Triggers", width = 200, color = { 0.66, 0.44, 0.16 },
  description = "Fires every day (or on the listed days) at a time, or on every multiple of an interval.",
  outputs = { { name = "fire", kind = "trigger" } },
  params = {
    { name = "at", type = "string", default = "", label = "at (HH:MM)" },
    { name = "every", type = "string", default = "", label = "every (5 min)" },
    { name = "days", type = "string", default = "", label = "days (mon,fri)" },
  },
}
