---
--- LSP utility functions for the todotxt plugin.
---
--- ==============================================================================
--- @module "todotxt.lsp.utils"

local parser = require("todotxt.parser")

local Kind = vim.lsp.protocol.CompletionItemKind

--- @class todotxt.lsp.utils
local utils = {}

--- Creates a CompletionItem with optional textEdit for triggered completions.
--- @param label string Completion text.
--- @param kind lsp.CompletionItemKind LSP completion kind.
--- @param category string Label detail for the item.
--- @param trigger string|nil Trigger character, or nil for manual completion.
--- @param pos lsp.Position|nil Zero-indexed cursor position, or nil.
--- @return lsp.CompletionItem item Completion item.
---@private
local function completion_item(label, kind, category, trigger, pos)
  local item = {
    label = label,
    kind = kind,
    labelDetails = { detail = " " .. category },
    detail = category,
  }
  if trigger and pos then
    item.textEdit = {
      range = {
        start = { line = pos.line, character = pos.character - 1 },
        ["end"] = { line = pos.line, character = pos.character },
      },
      newText = label,
    }
  end

  return item
end

--- Returns the 1-indexed start and end of every whole tag on a line.
--- A tag counts only when whitespace (or the line edge) surrounds it, so
--- `+proj` does not match inside `+project` or a word like `a+b`.
--- @param line string Task line to search.
--- @param prefix string Tag prefix, such as `+` or `@`.
--- @param name string Tag name without its prefix.
--- @return { s: integer, e: integer }[] spans One-indexed inclusive byte ranges.
---@private
local function tag_spans(line, prefix, name)
  local spans = {} ---@type {s: integer, e: integer}[]
  local needle = prefix .. name
  local init = 1

  while true do
    local s, e = line:find(needle, init, true)
    if not s then break end

    local before = s > 1 and line:sub(s - 1, s - 1) or ""
    local after = line:sub(e + 1, e + 1)
    local bounded = (before == "" or before:match("%s")) and (after == "" or after:match("%s"))

    if bounded then table.insert(spans, { s = s, e = e }) end
    init = e + 1
  end

  return spans
end

--- Scans a buffer for todos-txt tags and returns deduplicated collections.
--- @param buffer integer Buffer to scan.
--- @return todotxt.lsp.GatherData|nil data Deduplicated tags, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
function utils.gather(buffer)
  local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
  local projects = {} ---@type table<string, boolean>
  local contexts = {} ---@type table<string, boolean>
  local kv = { keys = {}, values = {} } ---@type {keys: table<string, boolean>, values: table<string, table<string, boolean>>}
  local failure = nil ---@type string|nil

  vim.iter(lines):each(function(line)
    if failure ~= nil then return end
    local parsed, err = parser.parse(line)
    if err ~= nil or parsed == nil then
      failure = err or "Could not parse task"
      return
    end
    vim.iter(parsed.projects):each(function(p) projects[p] = true end)
    vim.iter(parsed.contexts):each(function(c) contexts[c] = true end)
    vim.iter(parsed.kv):each(function(k, v)
      kv.keys[k] = true
      if not kv.values[k] then kv.values[k] = {} end
      kv.values[k][v] = true
    end)
  end)

  if failure ~= nil then return nil, failure end
  return { projects = projects, contexts = contexts, kv = kv }
end

--- Builds a list of CompletionItem from collected data.
--- @param data todotxt.lsp.GatherData Collected task fields.
--- @param trigger string|nil The completion trigger character ("(", "+", "@") or nil for manual invocation.
--- @param pos lsp.Position|nil Cursor position { line: integer, character: integer } when triggered.
--- @return lsp.CompletionItem[] items Completion items.
function utils.build_items(data, trigger, pos)
  local items = {}
  local all = trigger == nil

  local categories = {
    {
      cond = function() return (all or trigger == "(") and data.ring end,
      src = data.ring and data.ring:as_list() or {},
      prefix = "(",
      suffix = ")",
      kind = Kind.Keyword,
      cat = "Priority",
    },
    {
      cond = function() return all or trigger == "+" end,
      src = data.projects,
      prefix = "+",
      kind = Kind.Struct,
      cat = "Project",
    },
    {
      cond = function() return all or trigger == "@" end,
      src = data.contexts,
      prefix = "@",
      kind = Kind.Variable,
      cat = "Context",
    },
    {
      cond = function() return all end,
      src = data.kv.keys,
      prefix = "",
      suffix = ":",
      kind = Kind.Property,
      cat = "Key",
    },
  }

  vim.iter(categories):each(function(c)
    if not c.cond() then return end

    vim.iter(c.src):each(function(v, _) table.insert(items, completion_item(c.prefix .. v .. (c.suffix or ""), c.kind, c.cat, trigger, pos)) end)
  end)

  return items
end

--- Strips +project, @context, and key:value tags from a description.
--- @param text string Task description to clean.
--- @return string description Text without project, context, or metadata tags.
function utils.get_description(text)
  local parser_utils = require("todotxt.parser.utils")
  return parser_utils.collect_tags(text, parser_utils.empty())
end

--- Finds the +project or @context under the cursor.
--- @param line string Task line to inspect.
--- @param parsed ParsedLine Parsed fields for the line.
--- @param col integer 0-indexed cursor column
--- @return todotxt.lsp.Tag|nil tag Tag at the cursor, or nil if absent. Its column is one-indexed.
function utils.get_tag_under_cursor(line, parsed, col)
  local tags = {} ---@type {prefix: string, name: string}[]

  vim.iter(parsed.projects):each(function(n) table.insert(tags, { prefix = "+", name = n }) end)
  vim.iter(parsed.contexts):each(function(n) table.insert(tags, { prefix = "@", name = n }) end)

  local result = nil ---@type todotxt.lsp.Tag|nil
  vim.iter(tags):find(function(tag)
    local span = vim.iter(tag_spans(line, tag.prefix, tag.name)):find(function(item) return col >= item.s - 1 and col < item.e end)
    if not span then return false end
    result = { prefix = tag.prefix, name = tag.name, col = span.s }
    return true
  end)
  return result
end

--- Creates a Location for every occurrence of a tag on a line.
--- @param bufname string Document URI.
--- @param i integer 1-indexed line number
--- @param l string Task line to search.
--- @param prefix string Tag prefix, such as `+` or `@`.
--- @param name string Tag name without its prefix.
--- @return lsp.Location[] locations Locations of matching tags.
function utils.make_locations(bufname, i, l, prefix, name)
  return vim
    .iter(tag_spans(l, prefix, name))
    :map(
      ---@param span {s: integer, e: integer}
      function(span)
        return {
          uri = bufname,
          range = {
            start = { line = i - 1, character = span.s - 1 },
            ["end"] = { line = i - 1, character = span.e },
          },
        }
      end
    )
    :totable()
end

--- Creates a TextEdit for every occurrence of a tag rename on a line.
--- @param i integer 1-indexed line number
--- @param l string Task line to search.
--- @param prefix string Tag prefix, such as `+` or `@`.
--- @param name string Current tag name without its prefix.
--- @param new_name string Replacement tag name without its prefix.
--- @return lsp.TextEdit[] edits Text edits for matching tags.
function utils.make_text_edits(i, l, prefix, name, new_name)
  return vim
    .iter(tag_spans(l, prefix, name))
    :map(
      ---@param span {s: integer, e: integer}
      function(span)
        return {
          range = {
            start = { line = i - 1, character = span.s - 1 },
            ["end"] = { line = i - 1, character = span.e },
          },
          newText = prefix .. new_name,
        }
      end
    )
    :totable()
end

--- Dispatches an LSP method call to the matching handler.
--- @param handlers table<string, todotxt.lsp.Handler> Handlers indexed by LSP method.
--- @param method string LSP method name.
--- @param params todotxt.lsp.Params Parameters passed to the handler.
--- @param callback todotxt.lsp.Callback|nil Response callback, or nil for a notification.
--- @return boolean handled True if a handler exists.
function utils.dispatch(handlers, method, params, callback)
  local handler = handlers[method]
  if not handler then return false end

  local responded = false
  --- Send at most one response to a request.
  --- @param err lsp.ResponseError|nil LSP error, or nil on success.
  --- @param result? todotxt.lsp.Result Response value, or nil.
  ---@private
  local function respond(err, result)
    if responded then return end

    responded = true
    if callback then callback(err, result) end
  end
  local ok, err = pcall(handler, params, callback and respond or nil)
  if not ok then
    if callback and not responded then
      respond({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = tostring(err) })
      return true
    end

    vim.notify("[todotxt.lsp] handler error (" .. method .. "): " .. tostring(err), vim.log.levels.ERROR)
  end

  return true
end

return utils
