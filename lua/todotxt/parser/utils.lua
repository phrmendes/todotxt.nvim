---
--- Shared parser utilities.
---
--- ==============================================================================
--- @module "todotxt.parser.utils"

local utils = {}

--- Create an empty parsed task.
--- @return ParsedLine task Parsed task with empty fields.
function utils.empty()
  return {
    is_completed = false,
    priority = nil,
    date = { creation = nil, completion = nil },
    projects = {},
    contexts = {},
    kv = {},
    kv_pairs = {},
    description = "",
  }
end

--- Collect whitespace-delimited task tags and return the remaining text.
---@param text string Task description.
---@param result ParsedLine Parsed task to update.
---@return string description Text without recognized tags.
function utils.collect_tags(text, result)
  result.projects, result.contexts, result.kv, result.kv_pairs = {}, {}, {}, {}
  local words = {} ---@type string[]
  ---@param word string
  local function collect(word)
    local prefix = word:sub(1, 1)
    if prefix == "+" and #word > 1 then
      table.insert(result.projects, word:sub(2))
      return
    end

    if prefix == "@" and #word > 1 then
      table.insert(result.contexts, word:sub(2))
      return
    end

    local key, value = word:match("^([%w-]+):(%S+)$")
    if key and value and value:sub(1, 2) ~= "//" then
      result.kv[key] = value
      table.insert(result.kv_pairs, { key, value })
      return
    end

    table.insert(words, word)
  end

  vim.iter(text:gmatch("%S+")):each(collect)
  return table.concat(words, " ")
end

return utils
