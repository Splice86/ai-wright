-- modules/llm keeps its keys with modules/secrets. Without it, requiring llm's credentials
-- fails with a message that says what to copy; with a program's shared store, LLM.setup keeps
-- "key:<id>" there as "llm/<id>".
return function(t)
  t.test("without modules/secrets, llm says to copy it", function()
    local loaders = package.loaders or package.searchers
    local saved_loaders, saved_loaded = {}, {}
    for i, loader in ipairs(loaders) do saved_loaders[i] = loader end
    for name in pairs(package.loaded) do
      if name:match("^modules%.secrets") or name:match("^modules%.llm%.credentials$") then
        saved_loaded[name] = package.loaded[name]
        package.loaded[name] = nil
      end
    end
    for i, loader in ipairs(saved_loaders) do
      loaders[i] = function(name)
        if name:match("^modules%.secrets") then return "\n\tno file for " .. name .. " (hidden by this test)" end
        return loader(name)
      end
    end
    local ok, err = pcall(require, "modules.llm.credentials")
    for i, loader in ipairs(saved_loaders) do loaders[i] = loader end
    package.loaded["modules.llm.credentials"] = nil
    for name, module in pairs(saved_loaded) do package.loaded[name] = module end

    t.eq(ok, false)
    t.contains(tostring(err), "modules.llm needs modules.secrets")
    t.contains(tostring(err), "copy modules/secrets")
    t.ok(require("modules.llm.credentials").new, "and with it back, llm loads")
  end)

  t.test("LLM.setup with a program's secrets store keeps provider keys in it", function()
    local LLM = require("modules.llm")
    local Store = require("modules.secrets.store")
    local store = assert(Store.new({ backend = "memory" }))
    local kit = LLM.setup({ secrets = store, providers = LLM.Providers.new() })
    local ok, where = kit.credentials:set("key:openai", "sk-shared-0123456789")
    t.eq(ok, true); t.eq(where, "memory")
    t.eq(store:get("llm/openai"), "sk-shared-0123456789")
    t.eq(kit.credentials:get("key:openai"), "sk-shared-0123456789")
    t.eq(kit.credentials:describe("key:openai").present, true)
    t.eq(table.concat(store:list(), ","), "llm/openai")
    kit.credentials:delete("key:openai")
    t.eq(store:has("llm/openai"), false)
  end)
end
