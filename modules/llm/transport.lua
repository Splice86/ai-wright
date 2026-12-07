-- Transport: the HTTP transport `modules.llm` uses, which lives in `modules.web.transport`.
--
-- This file only re-exports it, so `require("modules.llm.transport")` keeps working:
-- `pick`, `available`, `run`, `fake`, `write_private`, `curl_config`, `curl_command` and the
-- rest are `modules.web.transport`'s. Its temporary files are labelled "llm".
--
-- `modules/llm` needs `modules/web`: a program that copies `modules/llm` copies `modules/web`
-- beside it.
local found, Web = pcall(require, "modules.web.transport")
if not found then
  if tostring(Web):find("module 'modules.web.transport' not found", 1, true) then
    error("modules.llm needs modules.web: copy modules/web from the ai-wright toolkit beside modules/llm", 0)
  end
  error(Web, 0)
end

local Transport = setmetatable({}, { __index = Web })

--- `modules.web.transport.temp_files`, with the directory labelled "llm" unless told otherwise.
function Transport.temp_files(label) return Web.temp_files(label or "llm") end

return Transport
