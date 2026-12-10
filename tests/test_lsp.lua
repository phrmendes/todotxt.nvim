local test = require("mini.test")
local utils = require("tests.utils")
local eq = test.expect.equality
local Kind = vim.lsp.protocol.CompletionItemKind

local child, T = utils.new_child_set()

--- Return the label of a completion item.
---@param item {label: string}
---@return string
local function label(item) return item.label end

--- Return the title of a code action.
---@param action {title: string}
---@return string
local function title(action) return action.title end

local parser_errors = test.new_set() ---@type table<string, fun()>
T["parser_errors"] = parser_errors

vim
  .iter({
    { name = "formatting", method = "textDocument/formatting", params = { textDocument = { uri = "" } } },
    { name = "references", method = "textDocument/references", params = { textDocument = { uri = "" }, position = { line = 0, character = 10 } } },
    {
      name = "prepare rename",
      method = "textDocument/prepareRename",
      params = { textDocument = { uri = "" }, position = { line = 0, character = 10 } },
    },
    {
      name = "rename",
      method = "textDocument/rename",
      params = { textDocument = { uri = "" }, position = { line = 0, character = 10 }, newName = "other" },
    },
  })
  :each(
    ---@param case {name: string, method: string, params: table}
    function(case)
      parser_errors[case.name .. " returns an error without editing the task"] = function()
        utils.setup_lsp_test(child, { "(A) Task +project" })
        ---@type {calls: integer, message: string, line: string}
        local result = child.lua(
          [[
          local method, params = ...

          require("todotxt.parser").use("ts")
          local get = vim.treesitter.query.get

          vim.treesitter.query.get = function() return nil end

          local calls, response = 0, nil

          require("todotxt.lsp").handlers[method](params, function(err)
            calls, response = calls + 1, err
          end)

          vim.treesitter.query.get = get
          return { calls = calls, message = response and response.message or "", line = vim.api.nvim_get_current_line() }
        ]],
          { case.method, case.params }
        )

        eq(result.calls, 1)
        eq(result.message:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
        eq(result.line, "(A) Task +project")
      end
    end
  )

T["completion"] = test.new_set()

T["completion"]["reports query failure once"] = function()
  utils.setup_lsp_test(child, { "Task +project" })
  ---@type {calls: integer, message: string}
  local result = child.lua([[
    require("todotxt.parser").use("ts")
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local calls, response = 0, nil
    local handler = require("todotxt.lsp").handlers[vim.lsp.protocol.Methods.textDocument_completion]

    handler({ textDocument = { uri = "" }, position = { line = 0, character = 0 } }, function(err)
      calls, response = calls + 1, err
    end)

    vim.treesitter.query.get = get
    return { calls = calls, message = response and response.message or "" }
  ]])

  eq(result.calls, 1)
  eq(result.message:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
end

T["completion"]["command reports a query error without changing the task"] = function()
  utils.setup_lsp_test(child, { "(A) Task +project" })
  ---@type {calls: integer, message: string, line: string}
  local result = child.lua([[
    require("todotxt.parser").use("ts")
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local calls, response = 0, nil
    local handler = require("todotxt.lsp").handlers[vim.lsp.protocol.Methods.workspace_executeCommand]

    handler({ command = "todotxt.cycle_priority", arguments = { { line = 0 } } }, function(err)
      calls, response = calls + 1, err
    end)

    vim.treesitter.query.get = get
    return { calls = calls, message = response and response.message or "", line = vim.api.nvim_get_current_line() }
  ]])

  eq(result.calls, 1)
  eq(result.message:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
  eq(result.line, "(A) Task +project")
end

T["completion"]["uses tags from the requested buffer"] = function()
  utils.setup_lsp_test(child, { "Current +wrong" })
  ---@type string
  local uri = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Target +project" })
    return vim.uri.from_buf(buf)
  ]])

  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = uri },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "+project"), true)
  eq(vim.list_contains(labels, "+wrong"), false)
end

T["completion"]["shows all priorities for current ring"] = function()
  utils.setup_lsp_test(child, { "(A) Task one", "Simple task" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "(A)"), true)
  eq(vim.list_contains(labels, "(B)"), true)
  eq(vim.list_contains(labels, "(C)"), true)

  ---@param item {label: string}
  ---@return boolean
  local function is_priority(item) return item.label:match("^%(%a%)$") ~= nil end
  local priority_items = vim.iter(items):filter(is_priority):totable()

  eq(#priority_items > 0, true)

  vim.iter(priority_items):each(
    ---@param i {label: string, kind: integer, labelDetails: {detail: string}}
    function(i)
      eq(Kind.Keyword, i.kind)
      eq(" Priority", i.labelDetails.detail)
    end
  )
end

T["completion"]["shows all projects from buffer"] = function()
  utils.setup_lsp_test(child, { "+myproject Task one", "+otherproj Task two" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "+myproject"), true)
  eq(vim.list_contains(labels, "+otherproj"), true)
end

T["completion"]["shows all contexts from buffer"] = function()
  utils.setup_lsp_test(child, { "@home Task one", "@work Task two" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "@home"), true)
  eq(vim.list_contains(labels, "@work"), true)
end

T["completion"]["shows dotted projects and contexts"] = function()
  utils.setup_lsp_test(child, { "+home.kitchen Task one", "@when_grandpa_is_home Task two" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "+home.kitchen"), true)
  eq(vim.list_contains(labels, "@when_grandpa_is_home"), true)
end

T["completion"]["shows all key: prefixes from buffer"] = function()
  utils.setup_lsp_test(child, { "due:2025-01-01 Task one", "effort:2h Task two" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "due:"), true)
  eq(vim.list_contains(labels, "effort:"), true)
end

T["completion"]["@ trigger restricts to contexts only"] = function()
  utils.setup_lsp_test(child, { "@home Task one", "+myproject Task two", "due:2025-01-01 Task three" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    context = { triggerCharacter = "@" },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "@home"), true)
  eq(vim.list_contains(labels, "+myproject"), false)
  eq(vim.list_contains(labels, "due:"), false)
end

T["completion"]["+ trigger restricts to projects only"] = function()
  utils.setup_lsp_test(child, { "@home Task one", "+myproject Task two", "due:2025-01-01 Task three" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    context = { triggerCharacter = "+" },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "+myproject"), true)
  eq(vim.list_contains(labels, "@home"), false)
  eq(vim.list_contains(labels, "due:"), false)
end

T["completion"]["( trigger restricts to priorities only"] = function()
  utils.setup_lsp_test(child, { "(A) Task one", "@home Task two", "+myproject Task three" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    context = { triggerCharacter = "(" },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "(A)"), true)
  eq(vim.list_contains(labels, "@home"), false)
  eq(vim.list_contains(labels, "+myproject"), false)
end

T["completion"]["deduplicates repeated tags"] = function()
  utils.setup_lsp_test(child, { "+proj Task one", "+proj Task two" })
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  ---@param item {label: string}
  ---@return boolean
  local function is_project(item) return item.label == "+proj" end
  local count = vim.iter(items):filter(is_project):totable()

  eq(1, #count)
end

T["completion"]["returns priorities even for empty buffer"] = function()
  utils.setup_lsp_test(child, {})
  utils.call_lsp_handler(child, "textDocument/completion", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type {label: string, kind: integer, labelDetails: {detail: string}}[]
  local items = child.lua_get("_G.lsp_result.items")

  local labels = vim.iter(items):map(label):totable()

  eq(vim.list_contains(labels, "(A)"), true)
  eq(vim.list_contains(labels, "(B)"), true)
  eq(vim.list_contains(labels, "(C)"), true)
end

T["formatting"] = test.new_set()

--- Format a task twice with each parser.
---@param line string
---@return {backend: string, formatted: string, repeated_edits: integer}[]
local function format_with_both_parsers(line)
  utils.setup_lsp_test(child, { line })
  return child.lua(
    [[
    local line = ...
    local parser = require("todotxt.parser")
    local handler = require("todotxt.lsp").handlers[vim.lsp.protocol.Methods.textDocument_formatting]

    return vim.iter({ "regex", "ts" }):map(function(backend)
      parser.use(backend)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
      local edits, failure

      handler({ textDocument = { uri = "" } }, function(err, result) failure, edits = err, result end)

      assert(not failure, vim.inspect(failure))
      local formatted = edits[1] and edits[1].newText or line

      vim.api.nvim_buf_set_lines(0, 0, -1, false, { formatted })

      handler({ textDocument = { uri = "" } }, function(err, result) failure, edits = err, result end)

      assert(not failure, vim.inspect(failure))
      return { backend = backend, formatted = formatted, repeated_edits = #edits }
    end):totable()
  ]],
    { line }
  )
end

T["formatting"]["preserves embedded tokens and is idempotent for both parsers"] = function()
  local line = "Task rec:+1w alice@example.com https://example.com/a+b due:2025-01-01 due:2025-02-01 +work @desk"
  local expected = "Task alice@example.com https://example.com/a+b rec:+1w due:2025-01-01 due:2025-02-01 @desk +work"

  vim.iter(format_with_both_parsers(line)):each(
    ---@param result {backend: string, formatted: string, repeated_edits: integer}
    function(result)
      eq(result.formatted, expected)
      eq(result.repeated_edits, 0)
    end
  )
end

T["formatting"]["preserves description dates with both parsers"] = function()
  local line = "2025-01-01 2025-02-02 Review +work @desk"
  local expected = "2025-01-01 2025-02-02 Review @desk +work"

  vim.iter(format_with_both_parsers(line)):each(
    ---@param result {backend: string, formatted: string, repeated_edits: integer}
    function(result)
      eq(result.formatted, expected)
      eq(result.repeated_edits, 0)
    end
  )
end

T["formatting"]["uses the requested buffer when another buffer is current"] = function()
  utils.setup_lsp_test(child, { "Current +wrong @other" })
  ---@type string
  local uri = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Target +project @context" })
    return vim.uri.from_buf(buf)
  ]])

  utils.call_lsp_handler(child, "textDocument/formatting", { textDocument = { uri = uri } })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "Target @context +project")
end

T["formatting"]["reorders incomplete task to canonical form"] = function()
  utils.setup_lsp_test(child, { "desc +proj @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "desc @ctx +proj")
end

T["formatting"]["reorders completed task to canonical form"] = function()
  utils.setup_lsp_test(child, { "x 2025-06-15 2025-01-01 desc +proj @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "x 2025-06-15 2025-01-01 desc @ctx +proj")
end

T["formatting"]["preserves priority in canonical order"] = function()
  utils.setup_lsp_test(child, { "(A) 2025-01-01 +proj desc @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "(A) 2025-01-01 desc @ctx +proj")
end

T["formatting"]["preserves done priority in canonical order"] = function()
  utils.setup_lsp_test(child, { "x (A) 2025-06-15 2025-01-01 +proj desc @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "x (A) 2025-06-15 2025-01-01 desc @ctx +proj")
end

T["formatting"]["preserves key:value pairs in canonical order"] = function()
  utils.setup_lsp_test(child, { "(A) 2025-01-01 desc due:2025-06-01 +proj @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "(A) 2025-01-01 desc due:2025-06-01 @ctx +proj")
end

T["formatting"]["collapses extra whitespace"] = function()
  utils.setup_lsp_test(child, { "(A)  2025-01-01   Test   task   +proj   @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "(A) 2025-01-01 Test task @ctx +proj")
end

T["formatting"]["emits no edits for already canonical line"] = function()
  utils.setup_lsp_test(child, { "(A) 2025-01-01 desc @ctx +proj" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 0)
end

T["formatting"]["skips empty lines without errors"] = function()
  utils.setup_lsp_test(child, { "", "+proj 2025-01-01 desc @ctx" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "2025-01-01 desc @ctx +proj")
end

T["formatting"]["preserves dotted tags in canonical order"] = function()
  utils.setup_lsp_test(child, { "+a.b.c @x.y.z Task" })
  utils.call_lsp_handler(child, "textDocument/formatting", {
    textDocument = { uri = "" },
  })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(#edits, 1)
  eq(edits[1].newText, "Task @x.y.z +a.b.c")
end

T["code_action"] = test.new_set()

T["code_action"]["executes the action in the requested buffer"] = function()
  utils.setup_lsp_test(child, { "Current task" })
  ---@type {target: string, current: string}
  local result = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Target task" })
    local lsp = require("todotxt.lsp")
    local methods = vim.lsp.protocol.Methods
    local action

    lsp.handlers[methods.textDocument_codeAction]({
      textDocument = { uri = vim.uri.from_buf(buf) },
      range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
    }, function(_, actions) action = actions[1].command end)

    lsp.handlers[methods.workspace_executeCommand](action, function() end)

    return { current = vim.api.nvim_get_current_line(), target = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] }
  ]])

  eq(result.current, "Current task")
  eq(result.target:match("^x ") ~= nil, true)
end

T["code_action"]["returns all expected action commands"] = function()
  utils.setup_lsp_test(child, { "Test task" })
  utils.call_lsp_handler(child, "textDocument/codeAction", {
    textDocument = { uri = "" },
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
  })

  ---@type {title: string, command: {command: string}}[]
  local actions = child.lua_get("_G.lsp_result")

  local titles = vim.iter(actions):map(title):totable()

  eq(vim.list_contains(titles, "Toggle done"), true)
  eq(vim.list_contains(titles, "Cycle priority"), true)
  eq(vim.list_contains(titles, "Sort tasks"), true)
  eq(vim.list_contains(titles, "Sort by priority"), true)
  eq(vim.list_contains(titles, "Sort by project"), true)
  eq(vim.list_contains(titles, "Sort by context"), true)
  eq(vim.list_contains(titles, "Sort by due date"), true)
  eq(vim.list_contains(titles, "Move done tasks"), true)
end

T["execute_command"] = test.new_set()

T["execute_command"]["toggle done marks task as completed"] = function()
  utils.setup_lsp_test(child, { "(A) 2025-01-01 Test task" })
  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.toggle_done",
    arguments = {},
  })

  local lines = utils.get_buffer_content(child)

  eq(lines[1]:match("^x ") ~= nil, true)
end

T["execute_command"]["cycle priority advances to next letter"] = function()
  utils.setup_lsp_test(child, { "(A) 2025-01-01 Test task" })
  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.cycle_priority",
    arguments = {},
  })

  local lines = utils.get_buffer_content(child)

  eq("(B) 2025-01-01 Test task", lines[1])
end

T["execute_command"]["move done moves completed tasks"] = function()
  utils.setup_lsp_test(child, { "x 2025-01-01 Completed task", "Pending task" })
  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.move_done",
    arguments = {},
  })

  eq(vim.NIL, child.lua_get("_G.lsp_err"))
  local lines = utils.get_buffer_content(child)

  eq({ "Pending task" }, lines)
  eq({ "x 2025-01-01 Completed task" }, child.lua_get("vim.fn.readfile(M.config.donetxt)"))
end

T["code_action"]["includes metadata sort commands when configured"] = function()
  local tasks = { "Task tag:alpha", "Task tag:gamma", "Task tag:beta" }
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, tasks)

  child.lua(string.format(
    [[
      M = require("todotxt")
      M.setup({ todotxt = %q, donetxt = %q, metadata = { tag = { sort = "asc" } } })
      M.toggle_todotxt()
    ]],
    todo_path,
    done_path
  ))

  utils.call_lsp_handler(child, "textDocument/codeAction", {
    textDocument = { uri = "" },
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
  })

  ---@type {title: string, command: {command: string}}[]
  local actions = child.lua_get("_G.lsp_result")

  local titles = vim.iter(actions):map(title):totable()

  eq(vim.list_contains(titles, "Sort by tag"), true)
end

T["execute_command"]["dispatches metadata sort by key"] = function()
  local tasks = { "Task tag:gamma", "Task tag:alpha", "Task tag:beta" }
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, tasks)

  child.lua(string.format(
    [[
      M = require("todotxt")
      M.setup({ todotxt = %q, donetxt = %q, metadata = { tag = { sort = "asc" } } })
      M.toggle_todotxt()
    ]],
    todo_path,
    done_path
  ))

  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.sort.metadata.tag",
    arguments = {},
  })

  local lines = utils.get_buffer_content(child)

  eq("Task tag:alpha", lines[1])
  eq("Task tag:beta", lines[2])
  eq("Task tag:gamma", lines[3])
end

T["execute_command"]["unconfigured metadata key is a silent no-op"] = function()
  utils.setup_lsp_test(child, { "Zebra", "Alpha" })
  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.sort.metadata.unknown",
    arguments = {},
  })

  local lines = utils.get_buffer_content(child)

  eq("Zebra", lines[1])
  eq("Alpha", lines[2])
end

T["formatting"]["keeps duplicate key:value pairs"] = function()
  utils.setup_lsp_test(child, { "due:2025-12-31 Task due:2025-01-01" })
  utils.call_lsp_handler(child, "textDocument/formatting", { textDocument = { uri = "" } })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(1, #edits)
  eq("Task due:2025-12-31 due:2025-01-01", edits[1].newText)
end

T["formatting"]["keeps duplicate metadata with the tree-sitter parser"] = function()
  utils.setup_lsp_test(child, { "due:2025-12-31 Task due:2025-01-01" })
  child.lua([[require('todotxt.parser').use('ts')]])
  utils.call_lsp_handler(child, "textDocument/formatting", { textDocument = { uri = "" } })

  ---@type lsp.TextEdit[]
  local edits = child.lua_get("_G.lsp_result")

  eq(1, #edits)
  eq("Task due:2025-12-31 due:2025-01-01", edits[1].newText)
end

T["execute_command"]["acts on the requested line, not the cursor"] = function()
  utils.setup_lsp_test(child, { "First task", "Second task" })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  utils.call_lsp_handler(child, "workspace/executeCommand", {
    command = "todotxt.toggle_done",
    arguments = { { line = 1 } },
  })

  local lines = utils.get_buffer_content(child)

  eq("First task", lines[1])
  eq(lines[2]:match("^x ") ~= nil, true)
end

T["references"] = test.new_set()

T["references"]["finds all lines with matching project tag"] = function()
  utils.setup_lsp_test(child, { "+proj Task one", "+proj Task two", "+other Task three" })
  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type lsp.Location[]
  local result = child.lua_get("_G.lsp_result")

  eq(2, #result)
end

T["references"]["uses the requested non-current buffer"] = function()
  utils.setup_lsp_test(child, { "Current +wrong" })
  ---@type string
  local uri = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Café +project", "Other +project" })
    return vim.uri.from_buf(buf)
  ]])

  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = uri },
    position = { line = 0, character = 7 },
  })

  ---@type lsp.Location[]
  local locations = child.lua_get("_G.lsp_result")

  eq(#locations, 2)
  eq(locations[1].uri, uri)
  eq(locations[1].range.start.character, 6)
end

T["references"]["finds hyphenated project tags"] = function()
  utils.setup_lsp_test(child, { "+my-proj Task one", "+my-proj Task two" })
  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = "" },
    position = { line = 0, character = 3 },
  })

  eq(2, #child.lua_get("_G.lsp_result"))
end

T["references"]["returns empty when no tag under cursor"] = function()
  utils.setup_lsp_test(child, { "Just a task" })
  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = "" },
    position = { line = 0, character = 5 },
  })

  ---@type lsp.Location[]
  local result = child.lua_get("_G.lsp_result")

  eq(0, #result)
end

T["references"]["finds dotted project tag"] = function()
  utils.setup_lsp_test(child, { "+home.kitchen Task one", "+home.kitchen Task two", "+other Task" })
  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type lsp.Location[]
  local result = child.lua_get("_G.lsp_result")

  eq(2, #result)
end

T["references"]["finds dotted context tag"] = function()
  utils.setup_lsp_test(child, { "@when_grandpa_is_home Task one", "@when_grandpa_is_home Task two" })
  utils.call_lsp_handler(child, "textDocument/references", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type lsp.Location[]
  local result = child.lua_get("_G.lsp_result")

  eq(2, #result)
end

-- Prepare rename -------------------------------------------------------------

T["prepare_rename"] = test.new_set()

T["prepare_rename"]["returns range for project tag under cursor"] = function()
  utils.setup_lsp_test(child, { "+oldproj Task one" })
  utils.call_lsp_handler(child, "textDocument/prepareRename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
  })

  ---@type lsp.Range
  local result = child.lua_get("_G.lsp_result")

  eq("table", type(result))
  eq(0, result.start.line)
  eq(0, result.start.character)
  eq(0, result["end"].line)
  eq(8, result["end"].character)
end

T["prepare_rename"]["returns nil when no tag under cursor"] = function()
  utils.setup_lsp_test(child, { "Just a task" })
  utils.call_lsp_handler(child, "textDocument/prepareRename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 5 },
  })

  ---@type userdata
  local result = child.lua_get("_G.lsp_result")

  eq(vim.NIL, result)
end

T["rename"] = test.new_set()

T["rename"]["renames all occurrences of a project tag"] = function()
  utils.setup_lsp_test(child, { "+oldproj Task one", "+oldproj Task two", "+otherproj Task three" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    newName = "newproj",
  })

  ---@type table<string, lsp.TextEdit[]>
  local changes = child.lua_get("_G.lsp_result.changes")
  local edits = assert(vim.tbl_values(changes)[1])

  eq(2, #edits)
  eq("+newproj", edits[1].newText)
  eq("+newproj", edits[2].newText)
end

T["rename"]["rejects names with spaces"] = function()
  utils.setup_lsp_test(child, { "+oldproj Task one" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    newName = "bad name",
  })

  ---@type lsp.ResponseError
  local err = child.lua_get("_G.lsp_err")

  eq(1, err.code)
end

T["rename"]["rejects empty new name"] = function()
  utils.setup_lsp_test(child, { "+oldproj Task one" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    newName = "",
  })

  ---@type lsp.ResponseError
  local err = child.lua_get("_G.lsp_err")

  eq(1, err.code)
end

T["rename"]["strips + or @ prefix from new name"] = function()
  utils.setup_lsp_test(child, { "+oldproj Task one" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    newName = "+newproj",
  })

  ---@type table<string, lsp.TextEdit[]>
  local changes = child.lua_get("_G.lsp_result.changes")
  local edits = assert(vim.tbl_values(changes)[1])

  eq(1, #edits)
  eq("+newproj", edits[1].newText)
end

T["rename"]["returns nil when no tag under cursor"] = function()
  utils.setup_lsp_test(child, { "Just a task" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 5 },
    newName = "newname",
  })

  ---@type userdata
  local result = child.lua_get("_G.lsp_result")

  eq(vim.NIL, result)
end

T["rename"]["uses UTF-8 positions in a non-current buffer"] = function()
  utils.setup_lsp_test(child, { "Current +wrong" })
  ---@type string
  local uri = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Café +proj", "Another +proj" })
    return vim.uri.from_buf(buf)
  ]])

  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = uri },
    position = { line = 0, character = 7 },
    newName = "renamed",
  })

  ---@type table<string, lsp.TextEdit[]>
  local changes = child.lua_get("_G.lsp_result.changes")
  local edits = changes[uri]

  eq(#edits, 2)
  eq(edits[1].range.start.character, 6)
  eq(edits[1].newText, "+renamed")
end

T["rename"]["renames every occurrence on a line"] = function()
  utils.setup_lsp_test(child, { "+proj one +proj two" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 2 },
    newName = "new",
  })

  local edits = vim.tbl_values(child.lua_get("_G.lsp_result.changes"))[1]

  eq(2, #edits)
  eq("+new", edits[1].newText)
  eq("+new", edits[2].newText)
end

T["rename"]["does not touch a longer dotted tag"] = function()
  utils.setup_lsp_test(child, { "+my.proj Task one", "+myXproj Task two" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 3 },
    newName = "your.proj",
  })

  local edits = vim.tbl_values(child.lua_get("_G.lsp_result.changes"))[1]

  eq(1, #edits)
end

T["rename"]["renames dotted project tag"] = function()
  utils.setup_lsp_test(child, { "+home.kitchen Task one", "+home.kitchen Task two" })
  utils.call_lsp_handler(child, "textDocument/rename", {
    textDocument = { uri = "" },
    position = { line = 0, character = 0 },
    newName = "home.renovation",
  })

  ---@type {changes: table<string, lsp.TextEdit[]>}
  local result = child.lua_get("_G.lsp_result")
  local changes = vim.tbl_values(result.changes)[1]

  eq(2, #changes)
  eq("+home.renovation", changes[1].newText)
  eq("+home.renovation", changes[2].newText)
end

T["initialize"] = test.new_set()

T["initialize"]["advertises utf-8 position encoding"] = function()
  utils.setup_lsp_test(child, { "test" })
  utils.call_lsp_handler(child, "initialize", { capabilities = {} })

  ---@type {capabilities: {positionEncoding: string, completionProvider: table, documentFormattingProvider: boolean, codeActionProvider: boolean, referencesProvider: boolean, renameProvider: {prepareProvider: boolean}, executeCommandProvider: {commands: string[]}}, serverInfo: {name: string}}
  local result = child.lua_get("_G.lsp_result")

  eq(result.capabilities.positionEncoding, "utf-8")
end

T["initialize"]["declares all server capabilities"] = function()
  utils.setup_lsp_test(child, { "test" })
  utils.call_lsp_handler(child, "initialize", { capabilities = {} })

  ---@type {capabilities: {positionEncoding: string, completionProvider: table, documentFormattingProvider: boolean, codeActionProvider: boolean, referencesProvider: boolean, renameProvider: {prepareProvider: boolean}, executeCommandProvider: {commands: string[]}}, serverInfo: {name: string}}
  local result = child.lua_get("_G.lsp_result")

  eq(result.capabilities.completionProvider ~= nil, true)
  eq(result.capabilities.documentFormattingProvider, true)
  eq(result.capabilities.codeActionProvider, true)
  eq(result.capabilities.referencesProvider, true)
  eq(result.capabilities.renameProvider.prepareProvider, true)
  eq("todotxt", result.serverInfo.name)
end

T["initialize"]["declares metadata commands when configured"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Task one" })

  child.lua(string.format(
    [[
      M = require("todotxt")
      M.setup({ todotxt = %q, donetxt = %q, metadata = { tag = { sort = "asc" }, due = { sort = "asc" } } })
      M.toggle_todotxt()
    ]],
    todo_path,
    done_path
  ))

  utils.call_lsp_handler(child, "initialize", { capabilities = {} })
  ---@type {capabilities: {positionEncoding: string, completionProvider: table, documentFormattingProvider: boolean, codeActionProvider: boolean, referencesProvider: boolean, renameProvider: {prepareProvider: boolean}, executeCommandProvider: {commands: string[]}}, serverInfo: {name: string}}
  local result = child.lua_get("_G.lsp_result")
  local commands = result.capabilities.executeCommandProvider.commands

  eq(vim.list_contains(commands, "todotxt.sort.metadata.tag"), true)
  eq(vim.list_contains(commands, "todotxt.sort.metadata.due"), true)
end

T["setup replaces and removes filetype hooks"] = function()
  local todo, done = utils.create_temp_file_paths(child)
  ---@type integer[]
  local result = child.lua(string.format(
    [[
      local starts = 0

      require("todotxt.lsp").start = function() starts = starts + 1 end

      local opts = { todotxt = %q, donetxt = %q }

      M.setup(opts)
      M.setup(opts)

      vim.api.nvim_exec_autocmds("FileType", { pattern = "todotxt" })

      local after_enabled = starts

      M.setup({ todotxt = %q, donetxt = %q, lsp = false })

      vim.api.nvim_exec_autocmds("FileType", { pattern = "todotxt" })

      return { after_enabled, starts }
    ]],
    todo,
    done,
    todo,
    done
  ))

  eq(result, { 1, 1 })
end

T["LSP handler errors produce a single response"] = function()
  ---@type {calls: integer, code: integer}
  local result = child.lua([[
    local lsp = require("todotxt.lsp")
    local original = vim.lsp.start
    local rpc

    vim.lsp.start = function(config)
      rpc = config.cmd({ on_exit = function() end })

      return 1
    end

    lsp.handlers["test/failure"] = function() error("expected failure") end

    lsp.start(vim.api.nvim_get_current_buf())
    vim.lsp.start = original
    local calls, response = 0

    rpc.request("test/failure", {}, function(err)
      calls = calls + 1
      response = err
    end)

    return { calls = calls, code = response and response.code }
  ]])

  eq(result, { calls = 1, code = vim.lsp.protocol.ErrorCodes.InternalError })
end

T["execute_command"]["rejects malformed arguments without editing tasks"] = function()
  utils.setup_lsp_test(child, { "Keep task" })
  ---@type {ok: boolean, calls: integer, code: integer|nil, line: string}[]
  local result = child.lua([[
    local lsp = require("todotxt.lsp")
    local invalid = { false, { false }, { { uri = 12 } }, { { line = -1 } }, { { line = 1.5 } } }

    return vim.iter(invalid):map(function(arguments)
      local calls, response = 0, nil

      local ok = pcall(lsp.handlers["workspace/executeCommand"], { command = "todotxt.cycle_priority", arguments = arguments }, function(err)
        calls, response = calls + 1, err
      end)

      return { ok = ok, calls = calls, code = response and response.code, line = vim.api.nvim_get_current_line() }
    end):totable()
  ]])

  vim.iter(result):each(
    ---@param case {ok: boolean, calls: integer, code: integer|nil, line: string}
    function(case)
      eq(case.ok, true)
      eq(case.calls, 1)
      eq(case.code, vim.lsp.protocol.ErrorCodes.InvalidParams)
      eq(case.line, "Keep task")
    end
  )
end

T["execute_command"]["each fixed action invokes its matching operation"] = function()
  ---@type string[]
  local result = child.lua([[
    local lsp = require("todotxt.lsp")

    lsp.set_config({ ring = M.config.ring })
    local names = { "toggle_todo_state", "cycle_priority", "sort_tasks", "sort_tasks_by_priority", "sort_tasks_by_project", "sort_tasks_by_context", "sort_tasks_by_due_date", "move_done_tasks" }
    local called = {}

    vim.iter(names):each(function(name) M[name] = function() table.insert(called, name) end end)

    local actions

    lsp.handlers["textDocument/codeAction"]({
      textDocument = { uri = vim.uri.from_buf(0) },
      range = { start = { line = 0 } },
    }, function(_, value) actions = value end)

    vim.iter(actions):each(function(action)
      lsp.handlers["workspace/executeCommand"](action.command, function(err) assert(not err) end)
    end)

    return called
  ]])

  eq(result, {
    "toggle_todo_state",
    "cycle_priority",
    "sort_tasks",
    "sort_tasks_by_priority",
    "sort_tasks_by_project",
    "sort_tasks_by_context",
    "sort_tasks_by_due_date",
    "move_done_tasks",
  })
end

return T
