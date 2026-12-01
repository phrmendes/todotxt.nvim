local test = require("mini.test")
local eq = test.expect.equality

local M = {}

M.mock = {}

--- Creates a child Neovim process with a test set pre-configured
--- with restart, cleanup, and stop hooks.
---@return table child
---@return table T
M.new_child_set = function()
  local child = test.new_child_neovim()
  local T = test.new_set({
    hooks = {
      pre_case = function() child.restart({ "-u", "scripts/init.lua" }) end,
      post_case = function()
        local cwd = child.lua_get("vim.fn.getcwd()")
        local test_files = child.lua_get(string.format("vim.fn.glob(%q, 0, 1)", cwd .. "/test_*"))
        vim.iter(test_files):each(function(file) child.lua(string.format("vim.fn.delete(%q)", file)) end)
      end,
      post_once = function()
        vim.fs.rm("/tmp/todotxt.nvim", { recursive = true, force = true })
        child.stop()
      end,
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

---@param child MiniTest.child
---@param text string
M.setup_todo_input = function(child, text) child.lua([[vim.ui.input = function(opts, callback) callback("]] .. text .. [[") end]]) end

---@param child MiniTest.child
---@param todo_suffix string?
---@param done_suffix string?
---@return string todo_path
---@return string done_path
---@return nil temp_dir
M.create_temp_file_paths = function(child, todo_suffix, done_suffix)
  local temp_id = child.lua_get("string.format('%d_%d', vim.uv.now(), math.random(1000, 9999))")
  local cwd = child.lua_get("vim.fn.getcwd()")

  local todo_path = cwd .. "/test_" .. temp_id .. "_" .. (todo_suffix or "todo.txt")
  local done_path = cwd .. "/test_" .. temp_id .. "_" .. (done_suffix or "done.txt")

  return todo_path, done_path, nil
end

---@param child MiniTest.child
---@param todo_name string?
---@param done_name string?
---@return string todo_path
---@return string done_path
M.create_local_file_paths = function(child, todo_name, done_name)
  local todo_path = child.lua_get(string.format("vim.env.PWD .. '/%s'", todo_name or "todo.txt"))
  local done_path = child.lua_get(string.format("vim.env.PWD .. '/%s'", done_name or "done.txt"))
  return todo_path, done_path
end

---@param child MiniTest.child
---@param file_path string
---@param tasks string[]?
M.create_test_todo_file = function(child, file_path, tasks)
  local task_list = tasks or M.DEFAULT_TEST_TASKS

  child.lua(string.format("vim.fn.writefile({ %s }, %q)", table.concat(vim.iter(task_list):map(function(task) return string.format("%q", task) end):totable(), ",\n\t\t\t"), file_path))
end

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
  child.lua(string.format("M.setup({ todotxt = %q, donetxt = %q })", todo_path, done_path))
  local bufnr = child.lua("M.toggle_todotxt(); return vim.api.nvim_get_current_buf()")
  return bufnr, todo_path, done_path
end

---@param child MiniTest.child
---@param todo_path string
---@param done_path string
---@param tasks string[]?
---@return integer bufnr
M.setup_local_files = function(child, todo_path, done_path, tasks)
  M.create_test_todo_file(child, todo_path, tasks)
  child.lua(string.format("M.setup({ todotxt = %q, donetxt = %q })", todo_path, done_path))
  return child.lua("M.toggle_todotxt(); return vim.api.nvim_get_current_buf()")
end

---@param child MiniTest.child
---@param ... string
M.cleanup_files = function(child, ...)
  vim.iter({ ... }):each(function(path)
    if path then
      if child.lua_get(string.format("vim.fn.isdirectory(%q)", path)) == 1 then
        child.lua(string.format("vim.fn.delete(%q, 'rf')", path))
      elseif child.lua_get(string.format("vim.fn.filereadable(%q)", path)) == 1 then
        child.lua(string.format("vim.fn.delete(%q)", path))
      end
    end
  end)
end

---@param child MiniTest.child
---@param temp_dir string?
M.cleanup_temp_dir = function(child, temp_dir)
  if temp_dir and child.lua_get(string.format("vim.fn.isdirectory(%q)", temp_dir)) == 1 then child.lua(string.format("vim.fn.delete(%q, 'rf')", temp_dir)) end
end

---@param child MiniTest.child
---@param file_path string
M.assert_file_not_exists = function(child, file_path) eq(child.lua_get(string.format("vim.fn.filereadable(%q)", file_path)), 0) end

---@param child MiniTest.child
---@param file_path string
M.assert_file_exists = function(child, file_path) eq(child.lua_get(string.format("vim.fn.filereadable(%q)", file_path)), 1) end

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

---@param child MiniTest.child
---@param bufnr integer?
---@return string[]
M.get_buffer_content = function(child, bufnr) return child.api.nvim_buf_get_lines(bufnr or 0, 0, -1, false) end

---@param child MiniTest.child
---@return integer bufnr
---@return integer win
M.toggle_todotxt = function(child)
  child.lua("M.toggle_todotxt()")
  return child.api.nvim_get_current_buf(), child.api.nvim_get_current_win()
end

---@param child MiniTest.child
---@param win integer
---@param line_num integer
M.toggle_line_todo_state = function(child, win, line_num)
  child.api.nvim_win_set_cursor(win, { line_num, 0 })
  child.lua("M.toggle_todo_state()")
end

---@param child MiniTest.child
---@return integer
M.count_completed_tasks = function(lines)
  return vim.iter(lines or {}):filter(function(line) return line:match("^x ") end):fold(0, function(count) return count + 1 end)
end

---@param child MiniTest.child
---@param config table? Ghost text configuration options
M.setup_ghost_text = function(child, config)
  local setup_config = config or { enable = true }
  child.lua(string.format("require('todotxt.ghost_text').setup(%s)", vim.inspect(setup_config)))
  child.lua("require('todotxt.ghost_text').update()")
  child.lua("ns_id = vim.api.nvim_get_namespaces()['todotxt_ghost_text']")
end

---@param child MiniTest.child
---@return table extmarks Extmarks array with details
M.get_extmarks_detailed = function(child) return child.lua_get("vim.api.nvim_buf_get_extmarks(0, ns_id, 0, -1, { details = true })") end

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
		local lsp = require('todotxt.lsp')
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
		M = require('todotxt')
		M.setup({ todotxt = %q, donetxt = %q })
		local lsp = require('todotxt.lsp')
		lsp.set_config({ ring = M.config.ring })
		M.toggle_todotxt()
	]],
    todo_path,
    done_path
  ))

  return todo_path, done_path
end

return M
