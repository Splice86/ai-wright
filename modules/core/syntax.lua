-- Syntax highlighting, line-local and opt-in.
--
-- A highlighter is a function `(line_text, line_number) -> spans`, where a span is
-- `{ from = <codepoint>, to = <codepoint>, kind = "keyword" | ... }`. The field draws the spans
-- in order; anything not covered is plain. Nothing here knows about LÖVE, fonts or colours.
--
-- It is deliberately line-local: a line is cheap to tokenize, a field can cache per source line,
-- and a file that a person is editing should not flicker because a half-typed `--[[` changed the
-- state of the next forty lines. Block comments that cross lines are a known limit, not a bug
-- hidden behind one.
--
-- `.txt`, unknown extensions and `syntax.for_path(...) == nil` are plain text. That is the point:
-- the notepad can open a README and show line numbers without pretending it understands prose.

local utf8x = require("modules.core.utf8x")

local syntax = {}

syntax.kinds = {
  "keyword", "type", "string", "number", "comment", "literal",
  "heading", "link", "preproc", "variable", "quote",
}

syntax.extensions = {}
syntax.languages = {}

local function add(spans, line, from_byte, to_byte, kind)
  if to_byte < from_byte then return end
  local from = utf8x.caret_at_byte(line, from_byte) + 1
  local to = utf8x.caret_at_byte(line, to_byte + 1)
  if to >= from then spans[#spans + 1] = { from = from, to = to, kind = kind } end
end

local function word_kind(word, spec)
  if spec.types and spec.types[word] then return "type" end
  if spec.keywords and spec.keywords[word] then return "keyword" end
  if spec.literals and spec.literals[word] then return "literal" end
  return nil
end

local function end_of_quoted(line, start, quote)
  local index = start + 1
  while index <= #line do
    local ch = line:sub(index, index)
    if ch == "\\" then
      index = index + 2
    elseif ch == quote then
      return index
    else
      index = index + 1
    end
  end
  return #line
end

local function generic(line, number, spec)
  local spans = {}
  local length = #line
  local index = 1

  if spec.preprocessor and line:match("^%s*#") then
    add(spans, line, 1, length, "preproc")
    return spans
  end
  if spec.headers and line:match("^%s*%[") then
    add(spans, line, 1, length, "keyword")
    return spans
  end

  local comment = spec.comment
  local comment_needs_space = spec.comment_needs_space == true

  while index <= length do
    local at_comment = false
    if comment and line:sub(index, index + #comment - 1) == comment
      and (not comment_needs_space or index == 1 or line:sub(index - 1, index - 1):match("%s")) then
      at_comment = true
    end
    if spec.block_comment and line:sub(index, index + 1) == spec.block_comment then
      local close = line:find(spec.block_comment_end, index + 2, true)
      add(spans, line, index, close and close + 1 or length, "comment")
      break
    end
    if at_comment then
      add(spans, line, index, length, "comment")
      break
    end

    local ch = line:sub(index, index)
    local string_quote = nil
    if spec.strings then
      for _, quote in ipairs(spec.strings) do
        if ch == quote then string_quote = quote break end
      end
    end
    if string_quote then
      local close = end_of_quoted(line, index, string_quote)
      add(spans, line, index, close, "string")
      index = close + 1
    elseif spec.long_strings and line:sub(index, index + 1) == "[[" then
      local close = line:find("]]", index + 2, true)
      add(spans, line, index, close and close + 1 or length, "string")
      index = (close or length) + 2
    elseif spec.variables and ch == "$" then
      local name = line:sub(index + 1):match("^[%a_][%w_]*")
      if name then
        add(spans, line, index, index + #name, "variable")
        index = index + #name + 1
      else
        index = index + 1
      end
    elseif ch:match("%d") then
      local number = line:sub(index):match("^0[xX]%x+")
        or line:sub(index):match("^%d[%d%.eE_+%-]*")
      number = number and number:gsub("[_%.eE+%-]+$", "") or ch
      add(spans, line, index, index + #number - 1, "number")
      index = index + #number
    elseif ch:match("[%a_]") then
      local word = line:sub(index):match("^[%a_][%w_]*") or ch
      local kind = word_kind(word, spec)
      if kind then add(spans, line, index, index + #word - 1, kind) end
      index = index + #word
    else
      index = index + 1
    end
  end
  return spans
end

local function markdown(line)
  local spans = {}
  if line:match("^%s*```") then
    add(spans, line, 1, #line, "string")
    return spans
  end
  if line:match("^%s*#+%s") then
    add(spans, line, 1, #line, "heading")
    return spans
  end
  if line:match("^%s*>") then
    add(spans, line, 1, #line, "quote")
    return spans
  end
  local index = 1
  while index <= #line do
    local ch = line:sub(index, index)
    if ch == "`" then
      local close = line:find("`", index + 1, true)
      add(spans, line, index, close or #line, "string")
      index = (close or #line) + 1
    elseif ch == "[" then
      local close = line:find("]", index + 1, true)
      if close then
        add(spans, line, index, close, "link")
        index = close + 1
      else
        index = index + 1
      end
    else
      index = index + 1
    end
  end
  return spans
end

local function register(name, spec)
  syntax.languages[name] = spec
  for _, extension in ipairs(spec.extensions or {}) do
    syntax.extensions[extension:lower()] = name
  end
end

local LUA_KEYWORDS = {
  ["and"]=true, ["break"]=true, ["do"]=true, ["else"]=true, ["elseif"]=true,
  ["end"]=true, ["for"]=true, ["function"]=true, ["goto"]=true, ["if"]=true,
  ["in"]=true, ["local"]=true, ["not"]=true, ["or"]=true, ["repeat"]=true,
  ["return"]=true, ["then"]=true, ["until"]=true, ["while"]=true,
}
local LUA_TYPES = { ["nil"]=true, ["true"]=true, ["false"]=true }
register("lua", {
  extensions = { "lua" },
  keywords = LUA_KEYWORDS, types = LUA_TYPES,
  comment = "--", strings = { '"', "'" }, long_strings = true,
})

local C_KEYWORDS = {
  ["auto"]=true, ["break"]=true, ["case"]=true, ["const"]=true, ["continue"]=true,
  ["default"]=true, ["do"]=true, ["else"]=true, ["enum"]=true, ["extern"]=true,
  ["for"]=true, ["goto"]=true, ["if"]=true, ["inline"]=true, ["register"]=true,
  ["restrict"]=true, ["return"]=true, ["sizeof"]=true, ["static"]=true, ["struct"]=true,
  ["switch"]=true, ["typedef"]=true, ["union"]=true, ["volatile"]=true, ["while"]=true,
}
local C_TYPES = {
  ["void"]=true, ["char"]=true, ["short"]=true, ["int"]=true, ["long"]=true,
  ["float"]=true, ["double"]=true, ["signed"]=true, ["unsigned"]=true,
  ["size_t"]=true, ["uint8_t"]=true, ["uint16_t"]=true, ["uint32_t"]=true,
  ["uint64_t"]=true, ["int8_t"]=true, ["int16_t"]=true, ["int32_t"]=true,
  ["int64_t"]=true, ["bool"]=true, ["true"]=true, ["false"]=true, ["NULL"]=true,
}
register("c", {
  extensions = { "c", "h", "cc", "cpp", "cxx", "hpp" },
  keywords = C_KEYWORDS, types = C_TYPES,
  comment = "//", block_comment = "/*", block_comment_end = "*/",
  strings = { '"', "'" }, preprocessor = true,
})

local TOML_LITERALS = { ["true"]=true, ["false"]=true }
register("toml", {
  extensions = { "toml" }, literals = TOML_LITERALS,
  comment = "#", comment_needs_space = true, strings = { '"', "'" }, headers = true,
})

local JSON_LITERALS = { ["true"]=true, ["false"]=true, ["null"]=true }
register("json", {
  extensions = { "json" }, literals = JSON_LITERALS, strings = { '"' },
})

local SHELL_KEYWORDS = {
  ["if"]=true, ["then"]=true, ["else"]=true, ["elif"]=true, ["fi"]=true,
  ["for"]=true, ["in"]=true, ["do"]=true, ["done"]=true, ["case"]=true,
  ["esac"]=true, ["while"]=true, ["until"]=true, ["function"]=true,
  ["local"]=true, ["export"]=true, ["return"]=true,
}
register("sh", {
  extensions = { "sh", "bash", "zsh" }, keywords = SHELL_KEYWORDS,
  comment = "#", comment_needs_space = true, strings = { '"', "'" }, variables = true,
})

register("markdown", {
  extensions = { "md", "markdown" },
  highlight = function(line) return markdown(line) end,
})

function syntax.register(name, spec)
  register(name, spec)
end

function syntax.language_for_path(path)
  local extension = tostring(path or ""):lower():match("%.([%w]+)$")
  return extension and syntax.extensions[extension] or nil
end

--- The highlighter for a path, or nil for plain text. `.txt` is deliberately nil.
function syntax.for_path(path)
  local name = syntax.language_for_path(path)
  if not name then return nil end
  local spec = syntax.languages[name]
  if not spec then return nil end
  return function(line, number)
    if spec.highlight then return spec.highlight(line, number) or {} end
    return generic(line or "", number or 1, spec)
  end
end

function syntax.highlight(name, line, number)
  local spec = syntax.languages[name]
  if not spec then return {} end
  if spec.highlight then return spec.highlight(line or "", number or 1) or {} end
  return generic(line or "", number or 1, spec)
end

return syntax
