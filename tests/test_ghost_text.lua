local test = require("mini.test")
local utils = dofile("tests/utils.lua")
local new_set, eq = test.new_set, test.expect.equality

local child, T = utils.new_child_set()

T["ghost_text.setup()"] = new_set()

T["ghost_text.setup()"]["initializes with default config when disabled"] = function()
  child.lua("require('todotxt.ghost_text').setup({ enable = false })")

  eq(child.lua_get("vim.api.nvim_get_namespaces()['todotxt_ghost_text'] ~= nil"), false)
end

T["ghost_text.setup()"]["initializes with custom config when enabled"] = function()
  child.lua([[
    require("todotxt.ghost_text").setup({
      enable = true,
      mappings = { ["(A)"] = "urgent", ["(B)"] = "important" },
      prefix = ">>> ",
      highlight = "ErrorMsg",
    })
  ]])

  eq(child.lua_get("vim.api.nvim_get_namespaces()['todotxt_ghost_text'] ~= nil"), true)
end

T["ghost_text.update()"] = new_set()

T["ghost_text.update()"]["returns query errors without throwing"] = function()
  ---@type {ok: boolean, err: string|userdata}
  local result = child.lua([[
    require("todotxt.ghost_text").setup({ enable = true })
    require("todotxt.parser").use("ts")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(A) Task" })
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local ok, err = pcall(require("todotxt.ghost_text").update)
    vim.treesitter.query.get = get
    return { ok = ok, err = err or vim.NIL }
  ]])

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
end

T["ghost_text.update()"]["displays ghost text for priority patterns"] = function()
  local tasks = {
    "(A) High priority task",
    "(B) Medium priority task",
    "(C) Low priority task",
    "Regular task without priority",
    "x (A) Completed high priority task",
  }

  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)

  ---@type {[4]: {virt_text: {[1]: string}[]}}[]
  local extmarks = utils.get_extmarks_detailed(child)

  eq(#extmarks, 4)

  local expected_texts = { "today", "tomorrow", "this week", "today" }

  vim.iter(extmarks):enumerate():each(function(i, extmark)
    local virt_text = extmark[4].virt_text[1][1] ---@type string

    eq(virt_text, " " .. expected_texts[i])
  end)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.update()"]["handles tasks with indentation"] = function()
  local tasks = {
    "  (A) Indented high priority task",
    "\t(B) Tab indented task",
    "    (C) Multiple space indented task",
  }

  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)
  eq(utils.get_extmarks_count(child), 3)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.update()"]["ignores malformed priority patterns"] = function()
  local tasks = {
    "(AA) Invalid double letter",
    "(1) Numeric priority",
    "(a) Lowercase priority",
    "() Empty priority",
    "( ) Space priority",
    "(A) Valid priority",
  }

  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)
  eq(utils.get_extmarks_count(child), 2)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.enable()"] = new_set()

T["ghost_text.enable()"]["enables ghost text and creates namespace"] = function()
  child.lua("require('todotxt.ghost_text').setup({ enable = false })")
  child.lua("require('todotxt.ghost_text').enable()")

  local ns_exists = child.lua_get("vim.api.nvim_get_namespaces()['todotxt_ghost_text'] ~= nil") ---@type boolean

  eq(ns_exists, true)
end

T["ghost_text.disable()"] = new_set()

T["ghost_text.disable()"]["clears all extmarks"] = function()
  local tasks = { "(A) Test task", "(B) Another task" }
  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)
  eq(utils.get_extmarks_count(child), 2)

  child.lua("require('todotxt.ghost_text').disable()")
  eq(utils.get_extmarks_count(child), 0)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.disable()"]["clears all buffers and reconfiguration restores updates"] = function()
  ---@type {enabled: integer[], disabled: integer[], reconfigured: integer[]}
  local result = child.lua([[
    local ghost = require("todotxt.ghost_text")

    ghost.setup({ enable = true })
    local first_buf = vim.api.nvim_get_current_buf()

    vim.api.nvim_buf_set_lines(first_buf, 0, -1, false, { "(A) First" })
    assert(not ghost.update())

    local second_buf = vim.api.nvim_create_buf(true, false)

    vim.api.nvim_set_current_buf(second_buf)
    vim.api.nvim_buf_set_lines(second_buf, 0, -1, false, { "(B) Second" })
    assert(not ghost.update())

    local namespace = vim.api.nvim_get_namespaces().todotxt_ghost_text

    local function counts()
      return {
        #vim.api.nvim_buf_get_extmarks(first_buf, namespace, 0, -1, {}),
        #vim.api.nvim_buf_get_extmarks(second_buf, namespace, 0, -1, {}),
      }
    end

    local enabled_counts = counts()

    ghost.setup({ enable = false })
    local disabled_counts = counts()

    ghost.setup({ enable = true })
    vim.api.nvim_set_current_buf(first_buf)
    assert(not ghost.update())
    return {
      enabled = enabled_counts,
      disabled = disabled_counts,
      reconfigured = counts(),
    }
  ]])

  eq(result, { enabled = { 1, 1 }, disabled = { 0, 0 }, reconfigured = { 1, 0 } })
end

T["ghost_text.toggle()"] = new_set()

T["ghost_text.toggle()"]["toggles between enabled and disabled states"] = function()
  local tasks = { "(A) Test task" }
  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)
  child.lua("require('todotxt.ghost_text').toggle()")
  eq(utils.get_extmarks_count(child), 0)

  child.lua("require('todotxt.ghost_text').toggle()")
  eq(utils.get_extmarks_count(child), 1)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.edge_cases"] = new_set()

T["ghost_text.edge_cases"]["handles empty buffer"] = function()
  child.cmd("new")
  utils.setup_ghost_text(child)
  eq(utils.get_extmarks_count(child), 0)
end

T["ghost_text.edge_cases"]["ignores priority patterns mid-line"] = function()
  local tasks = {
    "Some text (A) priority in middle",
    "End with (B)",
    "(C) Start correctly",
  }

  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child)
  eq(utils.get_extmarks_count(child), 1)

  utils.cleanup_files(child, todo_path, done_path)
end

T["ghost_text.edge_cases"]["handles disabled state gracefully"] = function()
  local tasks = { "(A) Test task" }
  local _, todo_path, done_path, _ = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.setup_ghost_text(child, { enable = false })
  child.lua("require('todotxt.ghost_text').update()")

  local ns_exists = child.lua_get("vim.api.nvim_get_namespaces()['todotxt_ghost_text'] ~= nil") ---@type boolean

  eq(ns_exists, false)

  utils.cleanup_files(child, todo_path, done_path)
end

return T
