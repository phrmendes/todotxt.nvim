---
--- Priority ring for cycling through todo.txt priority levels.
---
--- ==============================================================================
--- @module "todotxt.priority"

---@class Priority
local Priority = {}
Priority.__index = Priority

--- Creates a new priority ring from "A" up to max_priority.
--- @param max_priority string|nil Last priority letter (default "C")
--- @return Priority ring Priority ring.
function Priority.new(max_priority)
  if max_priority ~= nil and (type(max_priority) ~= "string" or not max_priority:match("^[A-Za-z]$")) then error("max_priority must be a single letter from A to Z", 0) end

  local last = string.byte((max_priority or "C"):upper())
  local range = vim.iter(vim.fn.range(string.byte("A"), last)):map(string.char):totable() ---@type string[]
  local next_map = {} ---@type table<string, string>

  ---@param i integer
  ---@param value string
  local function connect(i, value)
    if i < #range then next_map[value] = range[i + 1] end
  end
  vim.iter(range):enumerate():each(connect)

  return setmetatable({
    range = range,
    next_map = next_map,
    first = range[1],
  }, Priority)
end

--- Returns the next priority after the given one, or nil at end of range.
--- Returns the first priority if given nil.
--- @param priority string|nil Current priority, or nil to start the range.
--- @return string|nil next_priority Next priority, or nil at the end of the range.
function Priority:next(priority)
  if priority then return self.next_map[priority] end

  return self.first
end

--- Returns the full priority range as a list.
--- @return string[] priorities Priority letters in order.
function Priority:as_list() return self.range end

return Priority
