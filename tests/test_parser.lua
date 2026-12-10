local test = require("mini.test")
local utils = dofile("tests/utils.lua")
local eq = test.expect.equality

local child, T = utils.new_child_set()

T["query_errors"] = test.new_set()

T["query_errors"]["returns an error when the parser is not configured"] = function()
  ---@type {ok: boolean, value: userdata, error: string}
  local result = child.lua([[
    package.loaded["todotxt.parser"] = nil
    local ok, value, err = pcall(require("todotxt.parser").parse, "Task")
    return { ok = ok, value = value or vim.NIL, error = err or "" }
  ]])

  eq(result, { ok = true, value = vim.NIL, error = "Parser not configured" })
end

T["query_errors"]["returns a missing query error without throwing"] = function()
  ---@type {ok: boolean, task: userdata, err: string|userdata}
  local result = child.lua([[
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local ok, task, err = pcall(require("todotxt.parser.ts").parse, "(A) Task +project")
    vim.treesitter.query.get = get
    return { ok = ok, task = task or vim.NIL, err = err or vim.NIL }
  ]])

  eq(result.ok, true)
  eq(result.task, vim.NIL)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
end

T["query_errors"]["returns parser exceptions as errors"] = function()
  ---@type {ok: boolean, task: userdata, err: string|userdata}
  local result = child.lua([[
    local get = vim.treesitter.get_parser

    vim.treesitter.get_parser = function()
      return { parse = function() error("parser failed") end }
    end

    local ok, task, err = pcall(require("todotxt.parser.ts").parse, "Task +project")
    vim.treesitter.get_parser = get
    return { ok = ok, task = task or vim.NIL, err = err or vim.NIL }
  ]])

  eq(result.ok, true)
  eq(result.task, vim.NIL)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("parser failed", 1, true) ~= nil, true)
end

T["query_errors"]["parser acquisition failures leave task text unchanged"] = function()
  ---@type {missing_error: string, thrown_error: string, empty_error: string, lines: string[]}
  local result = child.lua([[
    local parser = require("todotxt.parser")

    parser.use("ts")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(B) Work" })
    local original = vim.treesitter.get_parser

    vim.treesitter.get_parser = function() return nil, "missing parser" end

    local missing_error = require("todotxt").cycle_priority() or ""

    vim.treesitter.get_parser = function() error("parser acquisition failed") end

    local thrown_error = require("todotxt").cycle_priority() or ""

    vim.treesitter.get_parser = function() return { parse = function() return {} end } end

    local empty_error = require("todotxt").cycle_priority() or ""

    vim.treesitter.get_parser = original
    return {
      missing_error = missing_error,
      thrown_error = thrown_error,
      empty_error = empty_error,
      lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
    }
  ]])

  assert(result.missing_error:find("missing parser", 1, true))
  assert(result.thrown_error:find("parser acquisition failed", 1, true))
  assert(result.empty_error:find("Could not parse todo.txt tree", 1, true))
  eq(result.lines, { "(B) Work" })
end

local priority_cases = test.new_set() ---@type table<string, fun()>
T["priority_extraction"] = priority_cases

vim
  .iter({
    { name = "priority present", line = "(A) Task", expected = { priority = "(A)", rest = "Task" } },
    { name = "priority absent", line = "Task", expected = { rest = "Task" } },
  })
  :each(
    ---@param case {name: string, line: string, expected: {priority?: string, rest: string}}
    function(case)
      priority_cases[case.name] = function()
        ---@type {value: {priority: string|nil, rest: string}|userdata, err: string|userdata}
        local result = child.lua(
          [[
          local line = ...
          local value, err = require("todotxt.utils").extract_priority(line)

          return { value = value or vim.NIL, err = err or vim.NIL }
        ]],
          { case.line }
        )

        eq(result.value, case.expected)
        eq(result.err, vim.NIL)
      end
    end
  )

T["parse_line"] = test.new_set()

T["parse_line"]["incomplete task with priority and date"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('(A) 2025-06-13 Task description')")

  eq(type(result), "table")
  eq(result.is_completed, false)
  eq(result.priority, "A")
  eq(result.date.creation, "2025-06-13")
  eq(result.description, "Task description")
  eq(result.projects, {})
  eq(result.contexts, {})
  eq(result.kv, {})
end

T["parse_line"]["completed task with priority and dual dates"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('x (A) 2025-06-13 2025-01-01 Completed task')")

  eq(result.is_completed, true)
  eq(result.priority, "A")
  eq(result.date.completion, "2025-06-13")
  eq(result.date.creation, "2025-01-01")
  eq(result.description, "Completed task")
end

T["parse_line"]["completed task without priority"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('x 2025-06-13 Simple completed')")

  eq(result.is_completed, true)
  eq(result.priority, nil)
  eq(result.date.completion, "2025-06-13")
  eq(result.description, "Simple completed")
end

T["parse_line"]["task with projects and contexts"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('(B) Task +work +personal @phone @home')")

  eq(result.is_completed, false)
  eq(result.priority, "B")
  eq(result.projects, { "work", "personal" })
  eq(result.contexts, { "phone", "home" })
  eq(result.description, "Task +work +personal @phone @home")
end

T["parse_line"]["task with dotted projects and contexts"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('(A) Task +home.kitchen @when_grandpa_is_home')")

  eq(result.is_completed, false)
  eq(result.priority, "A")
  eq(result.projects, { "home.kitchen" })
  eq(result.contexts, { "when_grandpa_is_home" })
end

T["parse_line"]["dotted tag with multiple sub-levels"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('Task +a.b.c @x.y.z')")

  eq(result.projects, { "a.b.c" })
  eq(result.contexts, { "x.y.z" })
end

T["parse_line"]["task with key-value metadata"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('Task due:2025-12-31 rec:+1w')")

  eq(result.kv.due, "2025-12-31")
  eq(result.kv.rec, "+1w")
  eq(result.description, "Task due:2025-12-31 rec:+1w")
end

T["parse_line"]["task without any formatting"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('Just a plain task')")

  eq(result.is_completed, false)
  eq(result.priority, nil)
  eq(result.description, "Just a plain task")
end

T["parse_line"]["mid-line priority is text, not priority"] = function()
  ---@type ParsedLine
  local result = child.lua([[return require('todotxt.parser').parse('Explain (A) option')]])

  eq(result.priority, nil)
  eq(result.description, "Explain (A) option")
end

T["parse_line"]["empty line"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('')")

  eq(type(result), "table")
  eq(result.description, "")
  eq(result.is_completed, false)
end

T["parse_line"]["regex fallback for malformed priority"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('(1) Numeric priority task')")

  eq(type(result), "table")
  eq(type(result.description), "string")
end

T["parse_line"]["regex fallback for invalid date"] = function()
  ---@type ParsedLine
  local result = child.lua("return require('todotxt.parser').parse('x 2025-13-01 Invalid month task')")

  eq(type(result), "table")
  eq(result.is_completed, true)
end

T["tree_sitter"] = test.new_set()

T["tree_sitter"]["matches regex parsing for representative tasks"] = function()
  ---@type {line: string, regex: ParsedLine, treesitter: ParsedLine}[]
  local results = child.lua([[
    local cases = {
      "",
      "Simple task",
      "(A) 2025-01-02 Café +home @desk due:2025-12-31",
      "x (B) 2025-01-03 2025-01-02 Done +home @desk",
      "Task +home.kitchen @work due:2025-01-01 due:2025-02-01",
      "Task rec:+1w alice@example.com https://example.com/a+b +work @desk",
    }
    local regex, ts = require("todotxt.parser.regex"), require("todotxt.parser.ts")

    return vim.iter(cases):map(function(line)
      local regex_task = assert(regex.parse(line))
      local ts_task, err = ts.parse(line)

      assert(ts_task, err)
      return { line = line, regex = regex_task, treesitter = ts_task }
    end):totable()
  ]])

  vim.iter(results):each(
    ---@param case {line: string, regex: ParsedLine, treesitter: ParsedLine}
    function(case) eq(case.treesitter, case.regex) end
  )
end

T["tree_sitter"]["both backends preserve description dates"] = function()
  ---@type {backend: string, line: string, built: string, description: string, creation: string|userdata, completion: string|userdata, expected_completion: string|userdata}[]
  local results = child.lua([[
    local parser = require("todotxt.parser")
    local cases = {
      { line = "2025-01-01 2025-02-02 Review launch", description = "2025-02-02 Review launch", creation = "2025-01-01" },
      { line = "x 2025-03-03 2025-01-01 2025-02-02 Review launch", description = "2025-02-02 Review launch", creation = "2025-01-01", completion = "2025-03-03" },
    }
    local results = {}

    vim.iter({ "regex", "ts" }):each(function(backend)
      parser.use(backend)

      vim.iter(cases):each(function(case)
        local parsed, err = parser.parse(case.line)

        assert(parsed, err)
        table.insert(results, {
          backend = backend,
          line = case.line,
          built = parser.build(parsed),
          description = parsed.description,
          creation = parsed.date.creation or vim.NIL,
          completion = parsed.date.completion or vim.NIL,
          expected_completion = case.completion or vim.NIL,
        })
      end)
    end)

    return results
  ]])

  vim.iter(results):each(
    ---@param case {backend: string, line: string, built: string, description: string, creation: string|userdata, completion: string|userdata, expected_completion: string|userdata}
    function(case)
      eq(case.built, case.line)
      eq(case.description, "2025-02-02 Review launch")
      eq(case.creation, "2025-01-01")
      eq(case.completion, case.expected_completion)
    end
  )
end

T["tree_sitter"]["both backends require date boundaries"] = function()
  ---@type {backend: string, name: string, line: string, built: string, description: string, creation: string|userdata, completion: string|userdata, priority: string|userdata, expected_description: string, expected_creation: string|userdata, expected_completion: string|userdata, expected_priority: string|userdata}[]
  local results = child.lua([[
    local parser = require("todotxt.parser")
    local cases = {
      { name = "incomplete date prefix", line = "2025-01-01launch", description = "2025-01-01launch" },
      { name = "completed date prefix", line = "x 2025-01-01launch", description = "2025-01-01launch" },
      { name = "second date prefix", line = "x 2025-03-03 2025-01-01launch", description = "2025-01-01launch", completion = "2025-03-03" },
      { name = "date at end", line = "2025-01-01", description = "", creation = "2025-01-01" },
      { name = "priority and date at end", line = "(A) 2025-01-01", description = "", creation = "2025-01-01", priority = "A" },
    }
    local results = {}
    vim.iter({ "regex", "ts" }):each(function(backend)
      parser.use(backend)
      vim.iter(cases):each(function(case)
        local parsed, err = parser.parse(case.line)
        assert(parsed, err)
        table.insert(results, {
          backend = backend, name = case.name, line = case.line, built = parser.build(parsed),
          description = parsed.description, creation = parsed.date.creation or vim.NIL, completion = parsed.date.completion or vim.NIL, priority = parsed.priority or vim.NIL,
          expected_description = case.description, expected_creation = case.creation or vim.NIL, expected_completion = case.completion or vim.NIL, expected_priority = case.priority or vim.NIL,
        })
      end)
    end)
    return results
  ]])
  vim.iter(results):each(
    ---@param result {backend: string, name: string, line: string, built: string, description: string, creation: string|userdata, completion: string|userdata, priority: string|userdata, expected_description: string, expected_creation: string|userdata, expected_completion: string|userdata, expected_priority: string|userdata}
    function(result)
      eq({ result.backend, result.name, result.built }, { result.backend, result.name, result.line })
      eq(result.description, result.expected_description)
      eq(result.creation, result.expected_creation)
      eq(result.completion, result.expected_completion)
      eq(result.priority, result.expected_priority)
    end
  )
end

T["tree_sitter"]["capture adds today's date before date-like task text"] = function()
  ---@type string[]
  local results = child.lua([[
    local parser = require("todotxt.parser")
    local utils = require("todotxt.utils")
    return vim.iter({ "regex", "ts" }):map(function(backend)
      parser.use(backend)
      local line, err = utils.format_new_todo("2025-01-01launch")
      assert(line, err)
      return line
    end):totable()
  ]])
  local expected = os.date("%Y-%m-%d") .. " 2025-01-01launch"
  eq(results, { expected, expected })
end

T["tree_sitter"]["keeps tags and metadata in the description"] = function()
  ---@type TodoTestBuiltLine
  local result = child.lua([[
    local parser = require("todotxt.parser")

    parser.use("ts")
    local parsed = parser.parse("(A) 2025-01-01 Pay +home @desk due:2025-02-01")
    parsed.built = parser.build(parsed)
    return parsed
  ]])

  eq(result.projects, { "home" })
  eq(result.contexts, { "desk" })
  eq(result.kv.due, "2025-02-01")
  eq(result.description, "Pay +home @desk due:2025-02-01")
  eq(result.built, "(A) 2025-01-01 Pay +home @desk due:2025-02-01")
end

T["tree_sitter"]["round-trips a completed task with priority and metadata"] = function()
  local line = "x (A) 2025-06-15 2025-01-01 Done +home @desk due:2025-12-31"
  ---@type {completed: boolean, built: string}
  local result = child.lua(string.format(
    [[
      local parser = require("todotxt.parser")

      parser.use("ts")
      local parsed = parser.parse(%q)
      return { completed = parsed.is_completed, built = parser.build(parsed) }
    ]],
    line
  ))

  eq(result.completed, true)
  eq(result.built, line)
end

T["tree_sitter"]["ignores a mid-line priority"] = function()
  ---@type ParsedLine
  local result = child.lua([[
    local parser = require("todotxt.parser")

    parser.use("ts")
    return parser.parse("Explain (A) option")
  ]])

  eq(result.priority, nil)
  eq(result.description, "Explain (A) option")
end

T["construct"] = test.new_set()

T["construct"]["build_line from parsed fields"] = function()
  ---@type string
  local result = child.lua([[
    local parser = require("todotxt.parser")
    return parser.build({
      is_completed = false,
      priority = "A",
      date = { creation = "2025-06-13", completion = nil },
      description = "Test task +work @phone due:2025-12-31",
    })
  ]])

  eq(result, "(A) 2025-06-13 Test task +work @phone due:2025-12-31")
end

T["construct"]["build_line completed task"] = function()
  ---@type string
  local result = child.lua([[
    local parser = require("todotxt.parser")
    return parser.build({
      is_completed = true,
      priority = "B",
      date = { creation = "2025-01-01", completion = "2025-06-13" },
      description = "Done task",
    })
  ]])

  eq(result, "x (B) 2025-06-13 2025-01-01 Done task")
end

T["construct"]["build_line minimal task"] = function()
  ---@type string
  local result = child.lua("return require('todotxt.parser').build({ description = 'Minimal' })")

  eq(result, "Minimal")
end

T["construct"]["build_line roundtrip"] = function()
  local original = "x (A) 2025-06-13 2025-01-01 Task +proj @ctx due:2025-12-31"
  ---@type string
  local result = child.lua(string.format(
    [[
      local parser = require("todotxt.parser")
      local parsed = parser.parse(%q)

      return parser.build(parsed)
    ]],
    original
  ))

  eq(result, original)
end

return T
