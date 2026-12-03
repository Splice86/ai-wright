-- Every page of the gallery, pressed all over, with no window.
--
-- The widget specs test each widget against a tidy fixture. This tests the screens a person
-- actually opens, with the callbacks the gallery really uses, by performing every action
-- every control offers. It is the net under everything else: it knows nothing about what a
-- page should do, only that nothing on it may raise.
local Testkit = require("modules.core.dev.testkit")
local pages = require("demo_pages")
local dialog = require("modules.core.dialog")
local filedialog = require("modules.core.filedialog")
local helpers = require("modules.core.spec.helpers")

-- The file dialog lists a folder through the backend; the headless one has no disk, so it is
-- given a small made-up one, rooted wherever the page asks to start (the real home folder is
-- never read): the exercise reaches the dialog's list, goes up and into folders and sees each
-- one listed differently.
local function list_directory(path)
  if path ~= "/" and path:sub(1, 8) ~= "/gallery" then path = "/gallery/home" end
  local name = path:match("([^/]+)$") or "root"
  return { path = path, dirs = { "projects" }, files = { name .. ".txt" } }
end

-- A page as the window shows it: the page, then the dialogs, the file dialog and the toast it
-- opens, drawn on top as the window draws them. New project is the window's real dialog, not a
-- stub, so pressing everything reaches its buttons.
-- `variant` (Testkit.variants) sizes the window, its scale and palette; the page fills it.
local function open_page(model, name, variant)
  local screen
  variant = variant or { width = 932, height = 672 }
  pages.attach(model, { open_new = function() pages.open_new_project(screen.ui) end,
    about = function() end, play = function() end })
  screen = Testkit.screen(function(ui)
    pages[name](ui, { x = 16, y = 16, w = variant.width - 32, h = variant.height - 32 })
    for _, id in ipairs({ "alert", "confirm", "prompt", "new-project" }) do dialog.draw(ui, id) end
    filedialog.draw(ui, "open")
    dialog.toast(ui, { id = "hello" })
  end, { width = variant.width, height = variant.height, scale = variant.scale, palette = variant.palette,
    program = model })
  screen.backend.list_directory = list_directory
  return screen
end

-- What is meant to do nothing a press can see. A read-only field takes focus and a selection and
-- changes nothing, which is what read-only means.
local function skip(node)
  return node.id == "readonly"
end

-- Everything the exercise finds fails the case: a control that does nothing, one under the
-- theme's minimum target, one cut short, outside the window or over another.
local STRICT = { layout = "fail", dead = "fail", skip = skip }
local function strict(extra)
  local opts = {}
  for key, value in pairs(STRICT) do opts[key] = value end
  for key, value in pairs(extra) do opts[key] = value end
  return opts
end

-- The variants repeat the whole exercise four times a page. Two passes each: the first press on
-- an option that is already chosen changes nothing, and only the second pass, after another option
-- was chosen, shows that it is not dead.
local ROUNDS_PER_VARIANT = 2

local NAMES = { "controls", "text", "lists", "files", "overlays", "layout", "pickers", "windows", "three_d" }

-- The exercise sees controls; a label is only drawn. These are the windows a page's plain text
-- must fit in: as designed, small, and at scale 2, where the stub's characters are twice as wide
-- too, so a label measured in fixed pixels shows up as text over text or text cut by its rect.
local TEXT_VARIANTS = {
  { name = "as designed", width = 932, height = 672, scale = 1 },
  { name = "small", width = 640, height = 400, scale = 1 },
  { name = "scale 2", width = 1864, height = 1344, scale = 2 },
}
-- The windows page is left out: its windows overlap one another on purpose, so their text does.
local TEXT_SKIP = { windows = true }

return function(t)
  for index, name in ipairs(NAMES) do
    if not TEXT_SKIP[name] then
      t.test("gallery page " .. index .. " (" .. name .. ") draws no text over text, cut by its rect or on a control's edge", function()
        local faults = {}
        for _, variant in ipairs(TEXT_VARIANTS) do
          pages.attach(pages.model(index), { open_new = function() end, about = function() end, play = function() end })
          local screen = Testkit.screen(function(ui)
            pages[name](ui, { x = 16, y = 16, w = variant.width - 32, h = variant.height - 32 })
          end, { width = variant.width, height = variant.height, scale = variant.scale, char_width = 8 * variant.scale })
          screen.frame(2)
          screen.backend.clear_log()
          screen.frame(1)
          for _, fault in ipairs(helpers.text_faults(screen.backend.log, variant.name)) do faults[#faults + 1] = fault end
          for _, fault in ipairs(helpers.text_on_edges(screen.backend.log, screen.ui.zones, screen.ui.theme.hairline,
            variant.name)) do faults[#faults + 1] = fault end
        end
        t.eq(#faults, 0, "\n      " .. table.concat(faults, "\n      "))
      end)
    end
  end

  -- A picture sized in fixed pixels stays small while everything around it doubles.
  t.test("every gallery image is twice as large at scale 2", function()
    local function images(index, name, scale)
      pages.attach(pages.model(index), { open_new = function() end, about = function() end, play = function() end })
      local screen = Testkit.screen(function(ui)
        pages[name](ui, { x = 16, y = 16, w = 932 * scale - 32, h = 672 * scale - 32 })
      end, { width = 932 * scale, height = 672 * scale, scale = scale })
      screen.frame(2)
      local found = {}
      for _, zone in ipairs(screen.ui.zones) do
        if zone.role == "image" then found[zone.id] = zone.rect end
      end
      return found
    end
    local seen = 0
    for index, name in ipairs(NAMES) do
      local at2 = images(index, name, 2)
      for id, r in pairs(images(index, name, 1)) do
        seen = seen + 1
        local big = at2[id]
        t.ok(big and big.w >= 2 * r.w - 1 and big.h >= 2 * r.h - 1, name .. ": image " .. tostring(id) .. " is "
          .. r.w .. "x" .. r.h .. " at scale 1 and " .. (big and (big.w .. "x" .. big.h) or "missing") .. " at scale 2")
      end
    end
    t.ok(seen > 0, "the gallery shows at least one image")
  end)

  for index, name in ipairs(NAMES) do
    t.test("gallery page " .. index .. " (" .. name .. ") survives every action on every control", function()
      local model = pages.model(index)
      local screen = open_page(model, name)
      local result = Testkit.exercise(screen, strict({ rounds = 3 }))
      t.ok(result.ok, result.message)
      t.ok(result.controls > 0, "the page offered nothing to press")
    end)

    t.test("gallery page " .. index .. " (" .. name .. ") survives it in a small window, at scale 2 and in every palette", function()
      local report = Testkit.variants(function(variant) return open_page(pages.model(index), name, variant) end,
        { width = 932, height = 672, exercise = strict({ rounds = ROUNDS_PER_VARIANT }) })
      t.ok(report.ok, report.message)
      for _, variant in ipairs(report.variants) do
        t.ok(variant.result.controls > 0, variant.name .. ": the page offered nothing to press")
      end
    end)
  end

  for index, name in ipairs(NAMES) do
    t.test("gallery page " .. index .. " (" .. name .. ") survives every control pressed by a finger", function()
      local model = pages.model(index)
      local screen = open_page(model, name)
      local result = Testkit.exercise(screen, strict({ rounds = 2, touch = true }))
      t.ok(result.ok, result.message)
      t.ok(result.controls > 0, "the page offered nothing to press")
    end)
  end

  t.test("New project: Cancel closes it with the name empty, Create refuses until there is one", function()
    local model = pages.model(5)
    local screen = open_page(model, "overlays")
    local bot = screen.bot
    bot:step(2)
    bot:click("#open:new")
    bot:step(2)
    t.ok(dialog.is_open(screen.ui, "new-project"))
    bot:click("label=Cancel")
    bot:step(2)
    t.ok(not dialog.is_open(screen.ui, "new-project"), "Cancel did not close the dialog")
    t.eq(model.message, "New project cancelled.")

    bot:click("#open:new")
    bot:step(2)
    bot:click("label=Create")
    bot:step(2)
    t.ok(dialog.is_open(screen.ui, "new-project"))
    t.eq(screen.ui:state("dialog:new-project").error, "A name is required.")
    bot:click("label=Cancel")
    bot:step(2)
    t.ok(not dialog.is_open(screen.ui, "new-project"), "Cancel did not close after a refused Create")
  end)

  t.test("on the controls page a finger alone flips every checkbox, switch, radio and tab, and drags the slider", function()
    local model = pages.model(1)
    pages.attach(model, { open_new = function() end, about = function() end, play = function() end })
    local screen = Testkit.screen(function(ui) pages.controls(ui, { x = 16, y = 16, w = 900, h = 640 }) end,
      { width = 932, height = 672 })
    local bot = screen.bot
    bot:step(2)
    -- Every control's value at once: a radio's choice is its group's value, not its own.
    local function value_of()
      local parts = {}
      for _, node in ipairs(bot:nodes()) do parts[#parts + 1] = tostring(node.id) .. "=" .. tostring(node.value) end
      return table.concat(parts, ";")
    end
    local tried = 0
    local changed_by_tap = 0
    for _, node in ipairs(bot:nodes()) do
      local role = node.role
      if (role == "checkbox" or role == "switch" or ((role == "radio" or role == "tab") and not node.value))
        and not node.disabled then
        local before = value_of()
        bot:tap("#" .. tostring(node.id))
        bot:step(1)
        if value_of() ~= before then changed_by_tap = changed_by_tap + 1 end
        if value_of() == before then
          -- Already chosen (a selected radio): then a mouse click must not change it either.
          bot:click("#" .. tostring(node.id))
          t.eq(value_of(), before, role .. " " .. tostring(node.id) .. " changes under a click but not a tap")
        end
        tried = tried + 1
      elseif role == "slider" then
        local before = value_of()
        bot:touch_drag("#" .. tostring(node.id), { x = node.rect.x + node.rect.w - 2, y = node.rect.y + node.rect.h / 2 })
        t.ok(value_of() ~= before, "the slider did not follow a finger")
        tried = tried + 1
      end
    end
    t.ok(tried >= 6, "tried " .. tried)
    t.ok(changed_by_tap >= 4, "taps changed " .. changed_by_tap .. " controls")
  end)

  t.test("File > Theme lists every registered theme, the current one checked", function()
    local model = pages.model(1)
    pages.attach(model, { open_new = function() end, about = function() end, play = function() end,
      theme = function(name) model.theme = name end })
    local themes
    for _, item in ipairs(pages.menus()[1].items) do
      if item.label == "Theme" then themes = item.items end
    end
    local labels, checked = {}, {}
    for index, item in ipairs(themes) do
      labels[index] = item.label
      if item.checked() then checked[#checked + 1] = item.label end
    end
    t.eq(table.concat(labels, ","), "Dark,Light,Midnight,Ember,Paper,High Contrast")
    t.eq(table.concat(checked, ","), "Dark")
    themes[6].action()
    t.eq(model.theme, "contrast")
    t.eq(themes[6].checked(), true)
    t.eq(themes[1].checked(), false)
  end)

  t.test("File > Theme > Dark and Light reach the gallery's theme handler", function()
    local model = pages.model(1)
    local themed = {}
    pages.attach(model, { open_new = function() end, about = function() end, play = function() end,
      theme = function(name) themed[#themed + 1] = name model.theme = name end })
    local menu = require("modules.core.menu")
    local screen = Testkit.screen(function(ui)
      menu.bar(ui, { id = "main", rect = { x = 0, y = 0, w = 420, h = 30 }, items = pages.menus() })
    end, { width = 900, height = 640 })
    screen.bot:step(2)
    screen.bot:menu({ "File", "Theme", "Light" })
    screen.bot:step(2)
    t.eq(model.theme, "light")
    screen.bot:menu({ "File", "Theme", "Dark" })
    screen.bot:step(2)
    t.eq(model.theme, "dark")
    t.eq(table.concat(themed, ","), "light,dark", "each pick called the handler once")
  end)

  t.test("the 3D demo's full-window screen and its menu survive every action", function()
    pages.attach(pages.model(9), { open_new = function() end, about = function() end, play = function() end })
    local chosen = {}
    local screen = Testkit.screen(function(ui)
      local choice = pages.play(ui, { x = 0, y = 0, w = 900, h = 640 }, true)
      if choice then chosen[choice] = true end
    end, { width = 900, height = 640 })
    local result = Testkit.exercise(screen, { rounds = 2 })
    t.ok(result.ok, result.message)
    t.ok(chosen.resume and chosen.restart and chosen.back, "all three menu buttons work")
    t.ok(pages.demo_game(), pages.demo_error())
    local running = pages.demo_state().level
    t.ok(running == "The outpost" or running == "The yard" or running == "The dark hill", "one of the demo's levels is running")
  end)
end
