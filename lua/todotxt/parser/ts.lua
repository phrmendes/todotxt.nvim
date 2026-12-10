---
--- Tree-sitter based todo.txt parser.
---
--- The todotxt grammar has no `date` or `priority` children under `done_task`,
--- so completion date and priority on completed lines are extracted via regex.
--- ts.parse strips the completion marker, optional priority, and completion
--- date before parsing the remainder as a `task` node.
---
--- ==============================================================================
--- @module "todotxt.parser.ts"

local patterns = {
  done = "^x%s+",
  date = "^(%d%d%d%d%-%d%d%-%d%d)%f[%s%z]",
}

local utils = require("todotxt.parser.utils")

local buf = nil ---@type integer|nil

local query = nil ---@type vim.treesitter.Query|nil

--- @class todotxt.parser.ts
local ts = {}

--- Load and cache the task parser query.
--- @return vim.treesitter.Query|nil query Cached Tree-sitter query, or nil on failure.
--- @return string|nil error Query load error, or nil on success.
---@private
local function get_query()
  if query then return query end

  local ok, result = pcall(vim.treesitter.query.get, "todotxt", "parser")
  if not ok then return nil, tostring(result) end
  if not result then return nil, "failed to load queries/todotxt/parser.scm" end

  query = result
  return query
end

--- Prepare the scratch buffer for task parsing.
---@param source string Task text.
---@return integer|nil buffer
---@return string|nil error
local function prepare_buffer(source)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    local created, result = pcall(vim.api.nvim_create_buf, false, true)
    if not created then return nil, tostring(result) end

    buf = result
  end

  local ok, err = pcall(vim.api.nvim_buf_set_lines, buf, 0, -1, false, { source })
  if not ok then return nil, tostring(err) end

  return buf
end

--- Collect task captures from a line.
--- @param source string Task text to parse.
--- @return TodoCapture[]|nil captures Captured fields, or nil on failure.
--- @return string|nil error Parser or query error, or nil on success.
function ts.captures(source)
  local buffer, err = prepare_buffer(source)
  if err ~= nil or buffer == nil then return nil, err or "Could not prepare task buffer" end

  local ok, ts_parser, parser_err
  ok, ts_parser, parser_err = pcall(vim.treesitter.get_parser, buffer, "todotxt")

  if not ok then return nil, tostring(ts_parser) end
  if not ts_parser then return nil, parser_err or "Could not create todo.txt parser" end

  local tree
  ok, tree = pcall(ts_parser.parse, ts_parser)
  if not ok then return nil, tostring(tree) end
  if not tree or vim.tbl_isempty(tree) then return nil, "Could not parse todo.txt tree" end

  local q
  q, err = get_query()
  if err ~= nil or q == nil then return nil, err or "Could not load todo.txt query" end

  local results

  ok, results = pcall(function()
    local captures = q:iter_captures(tree[1]:root(), buffer, 0, -1)

    ---@param capture_id integer
    ---@param ts_node TSNode
    ---@return TodoCapture
    local function capture(capture_id, ts_node)
      local _, sc, _, ec = ts_node:range()
      return {
        name = q.captures[capture_id],
        text = vim.treesitter.get_node_text(ts_node, buffer),
        col_start = sc,
        col_end = ec,
      }
    end

    return vim.iter(captures):map(capture):totable()
  end)

  if not ok then return nil, tostring(results) end

  return results
end

--- Parse a task with Tree-sitter.
--- @param line string Task line to parse.
--- @return ParsedLine|nil task Parsed task fields, or nil on failure.
--- @return string|nil error Parser or query error, or nil on success.
function ts.parse(line)
  local result = utils.empty()

  if line == "" then return result end

  local source = line

  if line:match(patterns.done) then
    result.is_completed = true
    source = line:gsub(patterns.done, "", 1)

    source = source:gsub("^%((%a)%)%s+", function(priority)
      result.priority = priority:upper()
      return ""
    end, 1)

    local date = source:match(patterns.date)
    if date then
      result.date.completion = date
      source = source:sub(#date + 1):gsub("^%s+", "")
    end
  end

  result.description = source

  local captures, err = ts.captures(source)
  if err ~= nil or captures == nil then return nil, err or "Could not collect task captures" end

  ---@param capture TodoCapture
  local function apply_capture(capture)
    if capture.name == "priority" then
      result.priority = capture.text:sub(2, -2)
      return
    end

    if capture.name == "date" and not result.date.creation then result.date.creation = capture.text end
  end

  vim.iter(captures):each(apply_capture)

  ---@param capture TodoCapture
  ---@return boolean
  local function is_prefix(capture) return capture.name == "priority" or capture.name == "date" end
  local prefix_captures = vim.iter(captures):filter(is_prefix):totable() ---@type TodoCapture[]

  table.sort(prefix_captures, function(a, b) return a.col_start > b.col_start end)

  ---@param acc string
  ---@param cap TodoCapture
  ---@return string
  local function remove_prefix(acc, cap) return acc:sub(1, cap.col_start) .. acc:sub(cap.col_end + 1) end
  result.description = vim.iter(prefix_captures):fold(source, remove_prefix):gsub("%s+", " "):match("^%s*(.-)%s*$")
  if not result.date.creation then
    local priority, date = result.description:match("^%((%a)%)%s+(%d%d%d%d%-%d%d%-%d%d)$")
    if priority and date and not result.priority and not result.is_completed then
      result.priority = priority:upper()
      result.date.creation = date
      result.description = ""
    else
      date = result.description:match("^(%d%d%d%d%-%d%d%-%d%d)$")
      if date then
        result.date.creation = date
        result.description = ""
      end
    end
  end

  utils.collect_tags(result.description, result)

  return result
end

--- @return todotxt.parser.ts
return ts
