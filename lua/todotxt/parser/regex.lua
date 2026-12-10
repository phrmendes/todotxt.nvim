---
--- Regex-based todo.txt parser.
---
--- ==============================================================================
--- @module "todotxt.parser.regex"

local patterns = {
  completed = "^x%s+",
  date = "%d%d%d%d%-%d%d%-%d%d",
}

local utils = require("todotxt.parser.utils")

--- @class todotxt.parser.regex
local regex = {}

--- Parse a task with regular expressions.
--- @param line string Task line to parse.
--- @return ParsedLine task Parsed task fields.
function regex.parse(line)
  local result = utils.empty()
  if line == "" then return result end

  result.is_completed = line:match(patterns.completed) ~= nil

  local stripped = line:gsub(patterns.completed, "")

  stripped = stripped:gsub("^%s*%((%a)%)%s*", function(letter)
    result.priority = letter:upper()
    return ""
  end, 1)

  stripped = stripped:gsub("^%s*", "")

  if result.is_completed and not result.priority then
    ---@param date string
    ---@param letter string
    local function take_priority(date, letter)
      result.priority = letter:upper()
      return date .. " "
    end

    stripped = stripped:gsub("^(" .. patterns.date .. ")%s+%((%a)%)%s+", take_priority, 1)
  end

  local first, second = stripped:match("^(" .. patterns.date .. ")%s+(" .. patterns.date .. ")%f[%s%z]")

  if not first then first = stripped:match("^(" .. patterns.date .. ")%f[%s%z]") end

  if result.is_completed then
    result.date.completion = first
    result.date.creation = second
  else
    result.date.creation = first
  end

  if first then stripped = stripped:gsub("^" .. patterns.date .. "%s*", "", 1) end
  if result.is_completed and second then stripped = stripped:gsub("^" .. patterns.date .. "%s*", "", 1) end
  result.description = stripped:match("^%s*(.-)%s*$")
  utils.collect_tags(result.description, result)

  return result
end

--- @return todotxt.parser.regex
return regex
