---
--- In-process LSP server for todotxt files.
---
--- Provides completion, formatting, code actions, references,
--- rename, and diagnostics through Neovim's vim.lsp.start().
---
--- ==============================================================================
--- @module "todotxt.lsp"

local parser = require("todotxt.parser")
local utils = require("todotxt.lsp.utils")

local get_line = require("todotxt.utils").get_line
local get_lines = require("todotxt.utils").get_lines

local Methods = vim.lsp.protocol.Methods

--- @class todotxt.lsp
--- @field handlers table<string, todotxt.lsp.Handler>
local lsp = { handlers = {} }

local config = { metadata = {} } ---@type {ring: Priority|nil, metadata: table<string, MetadataConfig>}

---@type {name: string, title: string, method: string}[]
local commands = {
  { name = "todotxt.toggle_done", title = "Toggle done", method = "toggle_todo_state" },
  { name = "todotxt.cycle_priority", title = "Cycle priority", method = "cycle_priority" },
  { name = "todotxt.sort.default", title = "Sort tasks", method = "sort_tasks" },
  { name = "todotxt.sort.priority", title = "Sort by priority", method = "sort_tasks_by_priority" },
  { name = "todotxt.sort.project", title = "Sort by project", method = "sort_tasks_by_project" },
  { name = "todotxt.sort.context", title = "Sort by context", method = "sort_tasks_by_context" },
  { name = "todotxt.sort.due_date", title = "Sort by due date", method = "sort_tasks_by_due_date" },
  { name = "todotxt.move_done", title = "Move done tasks", method = "move_done_tasks" },
}

--- Resolve the buffer requested by an LSP message.
--- @param params {textDocument: {uri: string}|nil} LSP parameters with an optional document URI.
--- @return integer buf Buffer for the URI, or the current buffer.
---@private
local function requested_buffer(params)
  local uri = params.textDocument and params.textDocument.uri
  return uri and uri ~= "" and vim.uri.to_buf(uri) or vim.api.nvim_get_current_buf()
end

--- Resolves the +project or @context tag at a cursor position.
--- @param buf integer Buffer containing the task.
--- @param position { line: integer, character: integer } Zero-indexed LSP cursor position.
--- @return todotxt.lsp.Tag|nil tag Tag at the cursor, or nil if absent.
--- @return string|nil error Parse error, or nil on success.
---@private
local function resolve_tag(buf, position)
  local line = get_line(buf, position.line)

  if not line then return nil end

  local parsed, err = parser.parse(line)
  if err ~= nil or parsed == nil then return nil, err or "Could not parse task" end

  return utils.get_tag_under_cursor(line, parsed, position.character)
end

--- Set the server configuration.
--- @param opts { ring: Priority, metadata?: table<string,MetadataConfig> } Priority ring and metadata configuration.
--- @return nil
lsp.set_config = function(opts)
  config.ring = opts.ring
  config.metadata = opts.metadata or {}
end

--- Start the task server for a buffer.
--- @param buf integer Buffer to attach to the server.
--- @return integer? client_id Client ID, or nil if the server does not start.
lsp.start = function(buf)
  ---@param dispatchers vim.lsp.rpc.Dispatchers
  ---@return todotxt.lsp.Server
  local function server(dispatchers)
    local closing = false

    return {
      request = function(method, params, callback) return utils.dispatch(lsp.handlers, method, params, callback) end,

      notify = function(method, params)
        if method == Methods.exit then
          closing = true
          dispatchers.on_exit(0, 15)
          return true
        end

        return utils.dispatch(lsp.handlers, method, params)
      end,

      is_closing = function() return closing end,

      terminate = function() closing = true end,
    }
  end

  return vim.lsp.start({ name = "todotxt", cmd = server }, { bufnr = buf, silent = true })
end

--- Return the task server capabilities.
--- @param _ lsp.InitializeParams Unused initialization parameters.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.InitializeResult) Receives the server capabilities.
--- @return nil
lsp.handlers[Methods.initialize] = function(_, callback)
  callback(nil, {
    capabilities = {
      positionEncoding = "utf-8",
      completionProvider = { triggerCharacters = { "(", "+", "@" } },
      documentFormattingProvider = true,
      codeActionProvider = true,

      executeCommandProvider = {
        commands = (function()
          ---@param command {name: string, title: string, method: string}
          ---@return string
          local function name(command) return command.name end
          local names = vim.iter(commands):map(name):totable()

          vim.iter(vim.tbl_keys(config.metadata)):each(function(key) table.insert(names, "todotxt.sort.metadata." .. key) end)

          return names
        end)(),
      },

      referencesProvider = true,
      renameProvider = { prepareProvider = true },
      textDocumentSync = 1,
    },

    serverInfo = {
      name = "todotxt",
      version = "1.0.0",
    },
  })
end

--- Complete task fields at the cursor.
--- @param params lsp.CompletionParams Document position and completion context.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.CompletionItem[]|nil) Receives completion items or an LSP error.
--- @return nil
lsp.handlers[Methods.textDocument_completion] = function(params, callback)
  local trigger = params.context and params.context.triggerCharacter
  local pos = params.position
  local data, err = utils.gather(requested_buffer(params))
  if err ~= nil or data == nil then return callback({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = err or "Could not gather tasks" }, nil) end

  data.ring = config.ring
  callback(nil, { items = utils.build_items(data, trigger, pos), isIncomplete = true })
end

--- Format task lines in the requested buffer.
--- @param params lsp.DocumentFormattingParams Document and formatting options.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.TextEdit[]|nil) Receives text edits or an LSP error.
--- @return nil
lsp.handlers[Methods.textDocument_formatting] = function(params, callback)
  local edits = {} ---@type lsp.TextEdit[]
  local failure = nil ---@type string|nil

  ---@param i integer
  ---@param line string
  local function format_line(i, line)
    if line == "" or failure ~= nil then return end

    local parsed, err = parser.parse(line)
    if err ~= nil or parsed == nil then
      failure = err or "Could not parse task"
      return
    end

    local fields = vim.deepcopy(parsed)
    fields.description = utils.get_description(parsed.description)
    local prefix = parser.build(fields)
    local parts = prefix ~= "" and { prefix } or {}

    vim.iter(parsed.kv_pairs or {}):each(function(pair) table.insert(parts, pair[1] .. ":" .. pair[2]) end)

    vim.iter(parsed.contexts):each(function(ctx) table.insert(parts, "@" .. ctx) end)

    vim.iter(parsed.projects):each(function(prj) table.insert(parts, "+" .. prj) end)

    local formatted = table.concat(parts, " ")

    if formatted == line then return end

    table.insert(edits, {
      newText = formatted,
      range = { start = { line = i - 1, character = 0 }, ["end"] = { line = i - 1, character = #line } },
    })
  end

  vim.iter(get_lines(requested_buffer(params))):enumerate():each(format_line)

  if failure ~= nil then return callback({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = failure }, nil) end

  callback(nil, edits)
end

--- Return task actions for the requested buffer.
--- @param params lsp.CodeActionParams Document range for the action.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.CodeAction[]) Receives the available code actions.
--- @return nil
lsp.handlers[Methods.textDocument_codeAction] = function(params, callback)
  ---@param key string
  ---@return lsp.CodeAction
  local function metadata_action(key)
    local title = "Sort by " .. key
    return {
      title = title,
      command = {
        title = title,
        command = "todotxt.sort.metadata." .. key,
        arguments = { { uri = params.textDocument.uri } },
      },
    }
  end

  local metacommands = vim.iter(vim.tbl_keys(config.metadata)):map(metadata_action):totable()

  ---@param cmd {name: string, title: string, method: string}
  ---@return lsp.CodeAction
  local function action(cmd)
    return {
      title = cmd.title,
      command = {
        title = cmd.title,
        command = cmd.name,
        arguments = { { line = params.range.start.line, uri = params.textDocument.uri } },
      },
    }
  end

  local actions = vim.iter(commands):map(action):totable()

  vim.list_extend(actions, metacommands)

  callback(nil, actions)
end

--- Execute a task command in the requested buffer.
--- @param params lsp.ExecuteCommandParams Command and optional document arguments.
--- @param callback fun(err: lsp.ResponseError|nil, result: table<string, boolean>|nil) Receives the command response or an LSP error.
--- @return nil
lsp.handlers[Methods.workspace_executeCommand] = function(params, callback)
  local todotxt = require("todotxt")

  ---@type table<string, fun(row: integer|nil): string|nil>
  local methods = {
    toggle_todo_state = todotxt.toggle_todo_state,
    cycle_priority = todotxt.cycle_priority,
    sort_tasks = todotxt.sort_tasks,
    sort_tasks_by_priority = todotxt.sort_tasks_by_priority,
    sort_tasks_by_project = todotxt.sort_tasks_by_project,
    sort_tasks_by_context = todotxt.sort_tasks_by_context,
    sort_tasks_by_due_date = todotxt.sort_tasks_by_due_date,
    move_done_tasks = todotxt.move_done_tasks,
  }

  ---@param cmd {name: string, title: string, method: string}
  ---@return boolean
  local function matches(cmd) return cmd.name == params.command end
  local command = vim.iter(commands):find(matches)

  local fn = command and methods[command.method]

  if not fn then
    local key = params.command:match("^todotxt%.sort%.metadata%.(.+)$")
    if not key then return callback({ code = 1, message = "Unknown command: " .. params.command }, {}) end

    fn = function(_) return todotxt.sort_by_metadata(key) end
  end

  local arguments = params.arguments
  if arguments ~= nil and (type(arguments) ~= "table" or not vim.islist(arguments)) then
    return callback({ code = vim.lsp.protocol.ErrorCodes.InvalidParams, message = "Invalid command arguments" }, nil)
  end

  local argument = arguments and arguments[1]
  if argument == nil then argument = {} end
  if type(argument) ~= "table" then return callback({ code = vim.lsp.protocol.ErrorCodes.InvalidParams, message = "Invalid command arguments" }, nil) end

  local uri, line = rawget(argument, "uri"), rawget(argument, "line")
  if uri ~= nil and type(uri) ~= "string" then return callback({ code = vim.lsp.protocol.ErrorCodes.InvalidParams, message = "Invalid document URI" }, nil) end

  if line ~= nil and (type(line) ~= "number" or line < 0 or line > 9007199254740991 or line % 1 ~= 0) then
    return callback({ code = vim.lsp.protocol.ErrorCodes.InvalidParams, message = "Invalid task line" }, nil)
  end

  local buf = uri and uri ~= "" and vim.uri.to_buf(uri) or vim.api.nvim_get_current_buf()
  local row = line and math.floor(line) or nil

  local ok, err = pcall(vim.api.nvim_buf_call, buf, function() return fn(row) end)

  if not ok or err ~= nil then return callback({ code = 2, message = tostring(err) }, {}) end

  callback(nil, {})
end

--- Find references to a task tag.
--- @param params lsp.ReferenceParams Document position of the tag.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.Location[]|nil) Receives matching locations.
--- @return nil
lsp.handlers[Methods.textDocument_references] = function(params, callback)
  local buf = requested_buffer(params)
  local tag, err = resolve_tag(buf, params.position)
  if err ~= nil then return callback({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = err }, nil) end

  if not tag then return callback(nil, {}) end

  local bufname = vim.uri.from_buf(buf)

  local locations = {}

  ---@param i integer
  ---@param line string
  local function collect(i, line) vim.list_extend(locations, utils.make_locations(bufname, i, line, tag.prefix, tag.name)) end
  vim.iter(get_lines(buf)):enumerate():each(collect)

  callback(nil, locations)
end

--- Find the range of a tag to rename.
--- @param params lsp.PrepareRenameParams Document position of the tag.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.PrepareRenameResult?) Receives the rename range, or nil if no tag exists.
--- @return nil
lsp.handlers[Methods.textDocument_prepareRename] = function(params, callback)
  local tag, err = resolve_tag(requested_buffer(params), params.position)
  if err ~= nil then return callback({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = err }, nil) end

  if not tag then return callback(nil, nil) end

  callback(nil, {
    start = { line = params.position.line, character = tag.col - 1 },
    ["end"] = { line = params.position.line, character = tag.col - 1 + #tag.name + 1 },
  })
end

--- Rename matching task tags.
--- @param params lsp.RenameParams Document position and new tag name.
--- @param callback fun(err?: lsp.ResponseError, result: lsp.WorkspaceEdit?) Receives edits or an LSP error.
--- @return nil
lsp.handlers[Methods.textDocument_rename] = function(params, callback)
  local buf = requested_buffer(params)
  local tag, err = resolve_tag(buf, params.position)
  if err ~= nil then return callback({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = err }, nil) end

  if not tag then return callback(nil, nil) end

  if not params.newName or params.newName == "" then return callback({ code = 1, message = "Invalid name: cannot be empty" }, {}) end

  local new_name = params.newName:gsub("^[+@]", "")

  if not new_name:match("^[^%s]+$") then return callback({ code = 1, message = "Invalid name: cannot contain spaces" }, {}) end

  local edits = {}

  ---@param i integer
  ---@param line string
  local function collect(i, line) vim.list_extend(edits, utils.make_text_edits(i, line, tag.prefix, tag.name, new_name)) end
  vim.iter(get_lines(buf)):enumerate():each(collect)

  local bufname = vim.uri.from_buf(buf)

  callback(nil, { changes = { [bufname] = edits } })
end

--- Acknowledge server shutdown.
--- @param _ nil Unused shutdown parameters.
--- @param callback fun(err: lsp.ResponseError|nil, result: nil) Receives the shutdown response.
lsp.handlers[Methods.shutdown] = function(_, callback) callback(nil, nil) end

return lsp
