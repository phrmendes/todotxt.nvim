local test = require("mini.test")
local eq = test.expect.equality

local M = {}

M.mock = {}

--- Creates a child Neovim process with a test set pre-configured
--- with restart, cleanup, and stop hooks.
---@return MiniTest.child child
---@return TodoTestSet T
M.new_child_set = function()
  local child = test.new_child_neovim()
  local temp_dir = nil ---@type string|nil
  ---@type TodoTestSet
  local T = test.new_set({
    hooks = {
      pre_case = function()
        temp_dir = vim.fn.tempname()
        vim.fn.mkdir(temp_dir, "p")
        local previous = vim.env.TODOTXT_TEST_DIR
        vim.env.TODOTXT_TEST_DIR = temp_dir
        local ok, err = pcall(child.restart, { "-u", "scripts/init.lua" })
        vim.env.TODOTXT_TEST_DIR = previous

        if not ok then
          local cleaned, cleanup_err = pcall(vim.fn.delete, temp_dir, "rf")
          if not cleaned or cleanup_err ~= 0 then vim.lsp.log.warn("[todotxt test] cleanup failed: " .. tostring(cleanup_err)) end
          error(err, 0)
        end
      end,

      post_case = function()
        local stopped, stop_err = pcall(child.stop)
        local dir = temp_dir
        temp_dir = nil
        local cleanup_err = nil ---@type string|nil

        if dir then
          local stat, err, code = vim.uv.fs_stat(dir)
          if not stat and code ~= "ENOENT" then cleanup_err = "Could not inspect test directory " .. dir .. ": " .. tostring(err) end
          if stat and vim.fn.delete(dir, "rf") ~= 0 then cleanup_err = "Could not remove test directory: " .. dir end
        end

        if not stopped and cleanup_err then error(tostring(stop_err) .. "\nCleanup failed: " .. cleanup_err, 0) end
        if not stopped then error(stop_err, 0) end
        if cleanup_err then error(cleanup_err, 0) end
      end,

      post_once = function() child.stop() end,
    },
  })

  return child, T
end

--- Mock vim.ui.input with a single canned response
---@param child MiniTest.child
---@param response string
M.mock.input = function(child, response) child.lua(string.format([[vim.ui.input = function(opts, callback) callback(%q) end]], response)) end

--- Mock vim.notify to capture messages without displaying
---@param child MiniTest.child
M.mock.notify = function(child)
  child.lua([[
    _G.mocked_notify = {}

    vim.notify = function(msg, level)
      _G.mocked_notify[1] = msg
      _G.mocked_notify[2] = level
    end
  ]])
end

--- Get the last message captured by mock.notify
---@param child MiniTest.child
---@return string|nil
M.mock.notify_message = function(child) return child.lua_get("_G.mocked_notify[1]") end

--- Return the last captured notification level.
---@param child MiniTest.child
---@return number|nil
M.mock.notify_level = function(child) return child.lua_get("_G.mocked_notify[2]") end

M.DEFAULT_TEST_TASKS = {
  "(A) Test task 1",
  "(B) Test task 2",
  "Simple task without priority",
}

M.PWD_TEST_TASKS = {
  "(A) PWD task 1",
  "(B) PWD task 2",
  "x 2025-01-01 PWD completed task",
}

M.RELATIVE_TEST_TASKS = {
  "(A) Relative task 1",
  "(B) Relative task 2",
  "Simple relative task",
}

--- Check a priority cycle for one task.
---@param child MiniTest.child
---@param initial_task string
---@param expected_result string
M.test_priority_cycle = function(child, initial_task, expected_result)
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, false, { initial_task })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.cycle_priority()")
  local result = M.get_buffer_content(child)[1]

  eq(result, expected_result)
end

--- Check a sorting function against expected tasks.
---@param child MiniTest.child
---@param sort_func string
---@param shuffled_tasks string[]
---@param expected_tasks string[]
M.test_sort_function = function(child, sort_func, shuffled_tasks, expected_tasks)
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, false, shuffled_tasks)
  child.lua("M." .. sort_func .. "()")
  local lines = M.get_buffer_content(child)

  eq(lines, expected_tasks)
end

--- Provide a response for task input.
---@param child MiniTest.child
---@param text string
M.setup_todo_input = function(child, text) child.lua([[local text = ...; vim.ui.input = function(_, callback) callback(text) end]], { text }) end

--- Create unique task file paths in the test directory.
---@param child MiniTest.child
---@param todo_suffix string?
---@param done_suffix string?
---@return string todo_path
---@return string done_path
---@return nil temp_dir
M.create_temp_file_paths = function(child, todo_suffix, done_suffix)
  local temp_dir = child.lua_get("vim.env.TODOTXT_TEST_DIR") ---@type string
  local id = vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  local todo_path = vim.fs.joinpath(temp_dir, id .. "_" .. (todo_suffix or "todo.txt"))
  local done_path = vim.fs.joinpath(temp_dir, id .. "_" .. (done_suffix or "done.txt"))

  return todo_path, done_path, nil
end

--- Create task file paths in the child working directory.
---@param child MiniTest.child
---@param todo_name string?
---@param done_name string?
---@return string todo_path
---@return string done_path
M.create_local_file_paths = function(child, todo_name, done_name)
  local dir = child.lua_get("vim.env.TODOTXT_TEST_DIR") ---@type string
  child.api.nvim_set_current_dir(dir)
  local todo_path = vim.fs.joinpath(dir, todo_name or "todo.txt")
  local done_path = vim.fs.joinpath(dir, done_name or "done.txt")

  return todo_path, done_path
end

--- Write a task file for a test.
---@param child MiniTest.child
---@param file_path string
---@param tasks string[]?
M.create_test_todo_file = function(child, file_path, tasks)
  local task_list = tasks or M.DEFAULT_TEST_TASKS

  child.lua([[local path, lines = ...; vim.fn.writefile(lines, path)]], { file_path, task_list })
end

--- Configure temporary task files and open the todo buffer.
---@param child MiniTest.child
---@param tasks string[]?
---@param todo_suffix string?
---@param done_suffix string?
---@return integer bufnr
---@return string todo_path
---@return string done_path
M.setup_temp_files = function(child, tasks, todo_suffix, done_suffix)
  local todo_path, done_path = M.create_temp_file_paths(child, todo_suffix, done_suffix)

  M.create_test_todo_file(child, todo_path, tasks)
  child.lua([[local todo, done = ...; M.setup({ todotxt = todo, donetxt = done })]], { todo_path, done_path })
  local bufnr = child.lua("M.toggle_todotxt(); return vim.api.nvim_get_current_buf()") ---@type integer
  return bufnr, todo_path, done_path
end

--- Configure task files and open the todo buffer.
---@param child MiniTest.child
---@param todo_path string
---@param done_path string
---@param tasks string[]?
---@return integer bufnr
M.setup_local_files = function(child, todo_path, done_path, tasks)
  M.create_test_todo_file(child, todo_path, tasks)
  child.lua([[local todo, done = ...; M.setup({ todotxt = todo, donetxt = done })]], { todo_path, done_path })
  return child.lua("M.toggle_todotxt(); return vim.api.nvim_get_current_buf()")
end

--- Remove test files and directories.
---@param child MiniTest.child
---@param ... string
M.cleanup_files = function(child, ...)
  vim.iter({ ... }):each(function(path)
    if not path then return end

    if child.lua_get(string.format("vim.fn.isdirectory(%q)", path)) == 1 then
      child.lua(string.format("vim.fn.delete(%q, 'rf')", path))
      return
    end

    if child.lua_get(string.format("vim.fn.filereadable(%q)", path)) == 1 then child.lua(string.format("vim.fn.delete(%q)", path)) end
  end)
end

--- Remove a temporary directory in the child process.
---@param child MiniTest.child
---@param temp_dir string?
M.cleanup_temp_dir = function(child, temp_dir)
  if temp_dir and child.lua_get(string.format("vim.fn.isdirectory(%q)", temp_dir)) == 1 then child.lua(string.format("vim.fn.delete(%q, 'rf')", temp_dir)) end
end

--- Assert that a file is absent.
---@param child MiniTest.child
---@param file_path string
M.assert_file_not_exists = function(child, file_path) eq(child.lua_get(string.format("vim.fn.filereadable(%q)", file_path)), 0) end

--- Assert that a file exists.
---@param child MiniTest.child
---@param file_path string
M.assert_file_exists = function(child, file_path) eq(child.lua_get(string.format("vim.fn.filereadable(%q)", file_path)), 1) end

--- Assert that a task has the expected completion fields.
---@param lines string[]
---@param line_num integer
---@param expected_date string
---@param task_text string
---@param has_priority boolean
M.assert_task_completed = function(lines, line_num, expected_date, task_text, has_priority)
  local pattern = has_priority and "^x %(%w%) %d%d%d%d%-%d%d%-%d%d" or "^x %d%d%d%d%-%d%d%-%d%d"
  local expected = has_priority and ("x (B) " .. expected_date) or ("x " .. expected_date)

  eq(lines[line_num]:match(pattern), expected)
  eq(lines[line_num]:match(task_text), task_text)
end

--- Read the child buffer lines.
---@param child MiniTest.child
---@param bufnr integer?
---@return string[]
M.get_buffer_content = function(child, bufnr) return child.api.nvim_buf_get_lines(bufnr or 0, 0, -1, false) end

--- Toggle the todo window and return its buffer and window.
---@param child MiniTest.child
---@return integer bufnr
---@return integer win
M.toggle_todotxt = function(child)
  child.lua("M.toggle_todotxt()")
  return child.api.nvim_get_current_buf(), child.api.nvim_get_current_win()
end

--- Toggle the task at a line in the child window.
---@param child MiniTest.child
---@param win integer
---@param line_num integer
M.toggle_line_todo_state = function(child, win, line_num)
  child.api.nvim_win_set_cursor(win, { line_num, 0 })
  child.lua("M.toggle_todo_state()")
end

--- Count completed task lines.
---@param lines string[]|nil
---@return integer
M.count_completed_tasks = function(lines)
  ---@param line string
  ---@return boolean
  local function completed(line) return line:match("^x ") ~= nil end
  ---@param count integer
  ---@return integer
  local function increment(count) return count + 1 end
  return vim.iter(lines or {}):filter(completed):fold(0, increment)
end

--- Configure ghost text and capture its namespace.
---@param child MiniTest.child
---@param config table? Ghost text configuration options
M.setup_ghost_text = function(child, config)
  local setup_config = config or { enable = true }

  child.lua(string.format("require('todotxt.ghost_text').setup(%s)", vim.inspect(setup_config)))
  child.lua("require('todotxt.ghost_text').update()")
  child.lua("ns_id = vim.api.nvim_get_namespaces()['todotxt_ghost_text']")
end

--- Return ghost text extmarks with details.
---@param child MiniTest.child
---@return table extmarks Extmarks array with details
M.get_extmarks_detailed = function(child) return child.lua_get("vim.api.nvim_buf_get_extmarks(0, ns_id, 0, -1, { details = true })") end

--- Count ghost text extmarks.
---@param child MiniTest.child
---@return number count Count of extmarks
M.get_extmarks_count = function(child) return child.lua_get("#vim.api.nvim_buf_get_extmarks(0, ns_id, 0, -1, {})") end

--- Calls an LSP handler in the child process and captures result in _G.
---@param child MiniTest.child
---@param method string
---@param params table
M.call_lsp_handler = function(child, method, params)
  child.lua(string.format(
    [[
      local lsp = require("todotxt.lsp")

      lsp.handlers[%q](%s, function(err, result)
        _G.lsp_err = err
        _G.lsp_result = result
      end)
    ]],
    method,
    vim.inspect(params)
  ))
end

--- Sets up a full LSP test environment in the child process.
---@param child MiniTest.child
---@param tasks string[]
---@return string todo_path
---@return string done_path
M.setup_lsp_test = function(child, tasks)
  local todo_path, done_path = M.create_temp_file_paths(child, "todo.txt", "done.txt")

  M.create_test_todo_file(child, todo_path, tasks)

  child.lua(string.format(
    [[
      M = require("todotxt")
      M.setup({ todotxt = %q, donetxt = %q })
      local lsp = require("todotxt.lsp")

      lsp.set_config({ ring = M.config.ring })
      M.toggle_todotxt()
    ]],
    todo_path,
    done_path
  ))

  return todo_path, done_path
end

return M
