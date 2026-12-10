---
--- Operations on individual todo.txt task lines.
---
--- ==============================================================================
--- @module "todotxt.task"

local parser = require("todotxt.parser")
local utils = require("todotxt.utils")

--- @class Task
local task = {}

--- @enum task.State
--- Task state: TODO (incomplete) or DONE (completed).
task.State = {
  TODO = "todo",
  DONE = "done",
}

--- Check if a task line is completed
--- @param line string Task line to inspect.
--- @return boolean|nil completed True if the task is complete, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
task.is_completed = function(line)
  local parsed, err = parser.parse(line)
  if err ~= nil or parsed == nil then return nil, err or "Could not parse task" end

  return parsed.is_completed
end

--- Format a task line to the desired state.
--- @param line string Task line to format.
--- @param state task.State Target task state.
--- @return string|nil line Task line in the requested state, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
task.format = function(line, state)
  local parsed, err = parser.parse(line)
  if err ~= nil or parsed == nil then return nil, err or "Could not parse task" end

  if state == task.State.DONE then
    parsed.is_completed = true
    parsed.date = parsed.date or {}
    parsed.date.completion = os.date(utils.DATE_FORMAT)
  else
    parsed.is_completed = false
    parsed.date = { creation = parsed.date and parsed.date.creation, completion = nil }
  end

  return parser.build(parsed)
end

--- Separate completed tasks from remaining tasks.
---@param todo string[]
---@param done string[]
---@return string[] remaining
---@return integer count
---@return string|nil error
function task.partition(todo, done)
  local remaining = {} ---@type string[]
  local count, failure = 0, nil ---@type integer, string|nil

  ---@param line string
  local function collect(line)
    if failure ~= nil then return end

    local completed, err = task.is_completed(line)
    if err ~= nil then
      failure = err
      return
    end

    if completed then
      table.insert(done, line)
      count = count + 1
      return
    end

    table.insert(remaining, line)
  end
  vim.iter(todo):each(collect)

  return remaining, count, failure
end

return task
