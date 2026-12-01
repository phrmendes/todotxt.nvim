---
--- Parser facade — delegates to RegexParser or TSParser based on setup.
--- All callers use parser.parse(line) / parser.build(fields) directly.
---
--- ==============================================================================
--- @module "todotxt.parser"

local parser = {}
local backend = nil ---@type todotxt.parser.regex|todotxt.parser.ts|nil

--- Select the parser backend.
--- @param which string "regex" or "ts"
function parser.use(which)
  if which == "ts" then
    backend = require("todotxt.parser.ts")
    return
  end

  backend = require("todotxt.parser.regex")
end

--- Parse a task with the selected backend.
--- @param line string Task line to parse.
--- @return ParsedLine|nil task Parsed task fields, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
function parser.parse(line)
  if not backend then return nil, "Parser not configured" end

  return backend.parse(line)
end

--- Build a task line from parsed fields.
--- @param fields ParsedLine Parsed fields used to build the line.
--- @return string line Formatted task line.
function parser.build(fields)
  local parts = {}

  if fields.is_completed then
    table.insert(parts, "x")
    if fields.priority then table.insert(parts, "(" .. fields.priority .. ")") end
    if fields.date and fields.date.completion then table.insert(parts, fields.date.completion) end
  else
    if fields.priority then table.insert(parts, "(" .. fields.priority .. ")") end
  end

  if fields.date and fields.date.creation then table.insert(parts, fields.date.creation) end

  if fields.description and fields.description ~= "" then table.insert(parts, fields.description) end

  return table.concat(parts, " ")
end

return parser
