--- Sort task lines in the current buffer.

local parser = require("todotxt.parser")
local utils = require("todotxt.utils")
local sorter = {}

--- Sort tasks by completion and a comparator.
---@param comparator SortComparator
---@return string|nil error
function sorter.sort(comparator)
  local lines = utils.get_lines()
  local parsed = {} ---@type table<string, ParsedLine>
  local failure = nil ---@type string|nil

  ---@param line string
  ---@return boolean
  local function parse(line)
    if parsed[line] then return false end

    local task, err = parser.parse(line)
    if err ~= nil or task == nil then
      failure = err or "Could not parse task"
      return true
    end

    parsed[line] = task
    return false
  end
  vim.iter(lines):find(parse)

  if failure ~= nil then return failure end

  return utils.sort_table(function(a, b)
    local first, second = parsed[a], parsed[b]
    if first.is_completed ~= second.is_completed then return second.is_completed end

    local result, err = comparator(a, b, first, second)
    if err ~= nil then error(err, 0) end

    return result or false
  end)
end

return sorter
