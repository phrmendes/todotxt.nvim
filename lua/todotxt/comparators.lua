--- Sorting comparator functions for todo.txt task lines.

local parser = require("todotxt.parser")
local comparators = {}

--- Parse two task lines when their fields are not available.
---@param a string
---@param b string
---@param first? ParsedLine
---@param second? ParsedLine
---@return ParsedLine|nil first
---@return ParsedLine|nil second
---@return string|nil error
local function parse_pair(a, b, first, second)
  local err = nil ---@type string|nil
  if not first then
    first, err = parser.parse(a)
  end

  if err ~= nil or first == nil then return nil, nil, err or "Could not compare tasks" end

  if not second then
    second, err = parser.parse(b)
  end

  if err ~= nil or second == nil then return nil, nil, err or "Could not compare tasks" end

  return first, second
end

--- Compare tasks by priority, date, and description.
---@param a string
---@param b string
---@param first? ParsedLine
---@param second? ParsedLine
---@return boolean|nil, string|nil
function comparators.default(a, b, first, second)
  local err
  first, second, err = parse_pair(a, b, first, second)
  if err or not first or not second then return nil, err end

  local pa, pb = first.priority or "Z", second.priority or "Z"
  if pa ~= pb then return pa < pb end

  local da = first.is_completed and (first.date.completion or "9999-12-31") or (first.date.creation or "9999-12-31")
  local db = second.is_completed and (second.date.completion or "9999-12-31") or (second.date.creation or "9999-12-31")
  if da ~= db then return da < db end

  return first.description < second.description
end

--- Compare tasks by priority.
---@param a string
---@param b string
---@param first? ParsedLine
---@param second? ParsedLine
---@return boolean|nil, string|nil
function comparators.priority(a, b, first, second)
  local err
  first, second, err = parse_pair(a, b, first, second)
  if err or not first or not second then return nil, err end

  local pa, pb = first.priority or "Z", second.priority or "Z"
  if pa == pb then return a < b end

  return pa < pb
end

--- Compare tasks by their first project.
---@param a string
---@param b string
---@param first? ParsedLine
---@param second? ParsedLine
---@return boolean|nil, string|nil
function comparators.project(a, b, first, second)
  local err
  first, second, err = parse_pair(a, b, first, second)
  if err or not first or not second then return nil, err end

  local pa, pb = first.projects[1] or "~~~", second.projects[1] or "~~~"
  if pa == pb then return a < b end

  return pa < pb
end

--- Compare tasks by their first context.
---@param a string
---@param b string
---@param first? ParsedLine
---@param second? ParsedLine
---@return boolean|nil, string|nil
function comparators.context(a, b, first, second)
  local err
  first, second, err = parse_pair(a, b, first, second)
  if err or not first or not second then return nil, err end

  local ca, cb = first.contexts[1] or "~~~", second.contexts[1] or "~~~"
  if ca == cb then return a < b end

  return ca < cb
end

--- Create a comparator for a metadata key.
---@param key string
---@param order string|function
---@return SortComparator
function comparators.metadata(key, order)
  return function(a, b, first, second)
    local err
    first, second, err = parse_pair(a, b, first, second)
    if err or not first or not second then return nil, err end

    local va, vb = first.kv[key], second.kv[key]
    if va and not vb then return true end
    if not va and vb then return false end
    if not va or not vb or va == vb then return a < b end

    if type(order) == "function" then
      if order(va, vb) then return true end
      if order(vb, va) then return false end

      return a < b
    end

    if order == "desc" then return va > vb end

    return va < vb
  end
end

--- Compare tasks by their due date.
comparators.due_date = comparators.metadata("due", "asc")

return comparators
