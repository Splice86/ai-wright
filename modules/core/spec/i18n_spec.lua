local Fs = require("modules.core.fs")
local I18n = require("modules.core.i18n")

return function(t)
  t.test("keys, nested keys, placeholders and plurals", function()
    local text = I18n.new()
    text:load("en", { menu = { start = "Start" }, greeting = "Hello, {name}! You have {count} mail.",
      coins = { zero = "no coins", one = "{count} coin", other = "{count} coins" } })
    t.eq(text:t("menu.start"), "Start")
    t.eq(text:t("greeting", { name = "Ada", count = 2 }), "Hello, Ada! You have 2 mail.")
    t.eq(text:t("greeting", { name = "Ada" }), "Hello, Ada! You have {count} mail.", "an unfilled placeholder stays visible")
    t.eq(text:t("coins", { count = 0 }), "no coins")
    t.eq(text:t("coins", { count = 1 }), "1 coin")
    t.eq(text:t("coins", { count = 7 }), "7 coins")
    t.eq(text:t("coins"), "{count} coins")
  end)

  t.test("a missing key falls back, then shows itself and is recorded", function()
    local text = I18n.new({ fallback = "en" })
    text:load("en", { a = "A", b = "B" })
    text:load("de", { a = "Ä" })
    t.eq(text:set_locale("de"), true)
    t.eq(text:t("a"), "Ä"); t.eq(text:t("b"), "B")
    t.eq(text:t("c.d"), "c.d"); text:t("c.d")
    t.eq(table.concat(text:missing(), ","), "c.d")
    t.eq(text:has("b"), true); t.eq(text:has("zzz"), false)
    local ok, why = text:set_locale("fr")
    t.eq(ok, false); t.contains(why, "fr")
    t.eq(text.locale, "de")
  end)

  t.test("check lists what each language lacks", function()
    local text = I18n.new()
    text:load("en", { a = "A", b = "B", n = { one = "1", other = "n" } })
    text:load("de", { a = "Ä", n = { one = "1", other = "n" }, extra = "X" })
    local ok, problems = text:check()
    t.eq(ok, false); t.eq(#problems, 2)
    t.eq(problems[1].key, "b"); t.eq(problems[1].problem, "missing")
    t.eq(problems[2].key, "extra"); t.eq(problems[2].problem, "not in en")
    text:load("de", { b = "B!" })
    t.eq(#select(2, text:check()), 1, "loading again extends a language")
  end)

  t.test("languages load from a folder of data files, and a custom plural rule is used", function()
    local text = I18n.new({ plural = { pl = function(n) return n == 1 and "one" or (n % 10 >= 2 and n % 10 <= 4 and (n % 100 < 10 or n % 100 >= 20)) and "few" or "other" end } })
    local loaded, errors = text:load_dir("content/text/", Fs.memory({
      ["content/text/en.lua"] = 'return { files = { one = "{count} file", other = "{count} files" } }',
      ["content/text/pl.lua"] = 'return { files = { one = "{count} plik", few = "{count} pliki", other = "{count} plików" } }',
      ["content/text/bad.lua"] = 'return require("os").date()',
      ["content/text/notes.txt"] = 'ignored',
    }))
    t.eq(loaded, 2); t.eq(#errors, 1); t.contains(errors[1].path, "bad.lua")
    t.eq(table.concat(text:locales(), ","), "en,pl")
    text:set_locale("pl")
    t.eq(text:t("files", { count = 1 }), "1 plik"); t.eq(text:t("files", { count = 3 }), "3 pliki"); t.eq(text:t("files", { count = 5 }), "5 plików")
  end)
end
