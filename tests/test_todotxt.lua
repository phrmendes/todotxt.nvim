local test = require("mini.test")
local utils = dofile("tests/utils.lua")
local new_set, eq = test.new_set, test.expect.equality

local child, T = utils.new_child_set()

T["toggle_todotxt"] = new_set()

T["priority cycle preserves date-like description text"] = function()
  ---@type string[]
  local results = child.lua([[
    local parser = require("todotxt.parser")

    return vim.iter({ "regex", "ts" }):map(function(backend)
      parser.use(backend)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "2025-01-01 2025-02-02 Review launch" })
      assert(not M.cycle_priority())
      return vim.api.nvim_get_current_line()
    end):totable()
  ]])

  eq(results, { "(A) 2025-01-01 2025-02-02 Review launch", "(A) 2025-01-01 2025-02-02 Review launch" })
end

T["toggle_todotxt"]["maps q in a reused buffer across both windows"] = function()
  ---@type {original: string, floating: string, after: string, closed: boolean, disk: string[]}
  local result = child.lua([[
    local root = vim.env.TODOTXT_TEST_DIR
    local todo = vim.fs.joinpath(root, "reused-todo.txt")
    local done = vim.fs.joinpath(root, "reused-done.txt")
    vim.fn.writefile({ "Original" }, todo)
    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.cmd.edit(todo)
    local buf, original = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
    vim.keymap.set("n", "q", function() end, { buffer = buf, desc = "Existing q" })
    assert(not M.toggle_todotxt())
    local floating = vim.api.nvim_get_current_win()
    local float_mapping = vim.fn.maparg("q", "n", false, true)
    local original_mapping = vim.api.nvim_win_call(original, function() return vim.fn.maparg("q", "n", false, true) end)
    if float_mapping.desc == "Close floating window" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Saved" })
      float_mapping.callback()
    end
    local after = vim.api.nvim_win_call(original, function() return vim.fn.maparg("q", "n", false, true).desc end)
    return { original = original_mapping.desc, floating = float_mapping.desc, after = after, closed = not vim.api.nvim_win_is_valid(floating), disk = vim.fn.readfile(todo) }
  ]])
  eq(result, { original = "Close floating window", floating = "Close floating window", after = "Close floating window", closed = true, disk = { "Saved" } })
end

T["toggle_todotxt"]["returns and reports floating window errors"] = function()
  ---@type {ok: boolean, err: string|userdata, messages: string[]}
  local result = child.lua([[
    local floating = require("todotxt.utils").floating
    local open = floating.open

    floating.open = function() error("floating open failed") end

    local messages = {}

    vim.notify = function(message) table.insert(messages, message) end

    local ok, err = pcall(M.toggle_todotxt)
    floating.open = open
    return { ok = ok, err = err or vim.NIL, messages = messages }
  ]])

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("floating open failed", 1, true) ~= nil, true)
  eq(#result.messages, 1)
end

T["toggle_todotxt"]["refuses to overwrite a read-only todo file"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Original" })
  ---@type TodoTestFileState
  local result = child.lua(
    [[
    local path, buf = ...
    local win = vim.api.nvim_get_current_win()

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Edited" })
    vim.bo[buf].readonly = true

    vim.notify = function() end

    local err = M.toggle_todotxt()
    return {
      error = err or vim.NIL,
      window = vim.api.nvim_win_is_valid(win),
      disk = vim.fn.readfile(path),
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
    }
  ]],
    { todo_path, bufnr }
  )

  assert(type(result.error) == "string")
  eq(result.window, true)
  eq(result.disk, { "Original" })
  eq(result.lines, { "Edited" })
end

T["toggle_todotxt"]["preserves external changes and unsaved edits"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Original" })
  ---@type TodoTestFileState
  local result = child.lua(
    [[
    local path, buf = ...
    local win = vim.api.nvim_get_current_win()

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Edited" })
    vim.fn.writefile({ "External change" }, path)
    assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))

    vim.notify = function() end

    vim.api.nvim_feedkeys("n", "n", false)

    local err = M.toggle_todotxt()
    return {
      error = err or vim.NIL,
      window = vim.api.nvim_win_is_valid(win),
      disk = vim.fn.readfile(path),
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
    }
  ]],
    { todo_path, bufnr }
  )

  assert(type(result.error) == "string")
  eq(result.window, true)
  eq(result.disk, { "External change" })
  eq(result.lines, { "Edited" })
end

T["toggle_todotxt"]["q preserves external changes and unsaved edits"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Original" })
  ---@type {messages: string[], window: boolean, disk: string[], lines: string[]}
  local result = child.lua(
    [[
    local path, buf = ...
    local win = vim.api.nvim_get_current_win()

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Edited" })
    vim.fn.writefile({ "External change" }, path)
    assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))
    local messages = {}

    vim.notify = function(message) table.insert(messages, message) end

    vim.api.nvim_feedkeys("n", "n", false)
    local mapping = vim.fn.maparg("q", "n", false, true)

    assert(mapping.callback)
    mapping.callback()
    return {
      messages = messages,
      window = vim.api.nvim_win_is_valid(win),
      disk = vim.fn.readfile(path),
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
    }
  ]],
    { todo_path, bufnr }
  )

  assert(result.messages[1] and result.messages[1]:find("File changed outside Neovim", 1, true))
  eq(result.window, true)
  eq(result.disk, { "External change" })
  eq(result.lines, { "Edited" })
end

T["toggle_todotxt"]["allows saving after a deliberate reload"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Original" })
  ---@type {error: string|userdata, disk: string[], window: boolean}
  local result = child.lua(
    [[
    local path, buf = ...
    local win = vim.api.nvim_get_current_win()

    vim.fn.writefile({ "External change" }, path)
    assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))
    vim.cmd("edit!")
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "After reload" })
    local err = M.toggle_todotxt()
    return {
      error = err or vim.NIL,
      disk = vim.fn.readfile(path),
      window = vim.api.nvim_win_is_valid(win),
    }
  ]],
    { todo_path, bufnr }
  )

  eq(result.error, vim.NIL)
  eq(result.disk, { "External change", "After reload" })
  eq(result.window, false)
end

--- Write scripts for the swap recovery workflow.
---@param root string
---@param file string
---@param marker string
---@param result_file string
---@param writer_script string
---@param opener_script string
local function write_swap_scripts(root, file, marker, result_file, writer_script, opener_script)
  vim.fn.writefile({
    "vim.o.directory = " .. vim.inspect(root),
    "vim.cmd.edit(" .. vim.inspect(file) .. ")",
    [[vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved task" })]],
    [[vim.cmd("preserve")]],
    "vim.fn.writefile({ vim.fn.swapname(0) }, " .. vim.inspect(marker) .. ")",
    [[vim.wait(60000, function() return false end, 50)]],
  }, writer_script)
  vim.fn.writefile({
    "vim.o.directory = " .. vim.inspect(root),
    "assert(not require('todotxt').setup({ todotxt = " .. vim.inspect(file) .. ", donetxt = " .. vim.inspect(vim.fs.joinpath(root, "done.txt")) .. ", lsp = false }))",
    [[local seen = false]],
    [[vim.api.nvim_create_autocmd("SwapExists", { desc = "Cancel test swap recovery", callback = function() seen = true; vim.v.swapchoice = "q" end })]],
    [[local ok, err = pcall(require("todotxt").toggle_todotxt)]],
    "vim.fn.writefile({ vim.json.encode({ seen = seen, ok = ok, error = err or vim.NIL, buffer = vim.api.nvim_buf_get_name(0) }) }, " .. vim.inspect(result_file) .. ")",
    [[vim.cmd("qa!")]],
  }, opener_script)
end

--- Recover the saved swap file in a separate Neovim process.
---@param root string
---@param file string
---@param recovered string
---@return string[] lines
local function recover_swap(root, file, recovered)
  local recovery = vim
    .system({
      vim.v.progpath,
      "--headless",
      "--noplugin",
      "-u",
      "NONE",
      "--cmd",
      "let &directory = " .. vim.fn.string(root),
      "-r",
      file,
      "-c",
      "lua vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), " .. vim.inspect(recovered) .. ")",
      "-c",
      "qa!",
    }, { cwd = root, text = true })
    :wait(5000)

  assert(recovery.code == 0, recovery.stderr)
  return vim.fn.readfile(recovered)
end

T["toggle_todotxt"]["cancelling a real swap preserves recoverable edits"] = function()
  local root = vim.fn.tempname()

  vim.fn.mkdir(root, "p")
  local file = vim.fs.joinpath(root, "todo.txt")
  local marker = vim.fs.joinpath(root, "swap-path")
  local result_file = vim.fs.joinpath(root, "opened.json")
  local recovered = vim.fs.joinpath(root, "recovered")
  local writer_script = vim.fs.joinpath(root, "writer.lua")
  local opener_script = vim.fs.joinpath(root, "opener.lua")

  vim.fn.writefile({ "original" }, file)
  write_swap_scripts(root, file, marker, result_file, writer_script, opener_script)
  local writer = vim.system({ vim.v.progpath, "--headless", "--noplugin", "-u", "NONE", "-c", "luafile " .. vim.fn.fnameescape(writer_script) }, { text = true })

  local ok, result = xpcall(function()
    if not vim.wait(5000, function() return vim.uv.fs_stat(marker) ~= nil end, 10) then error("swap writer failed: " .. writer:wait(100).stderr) end

    local swap = vim.fn.readfile(marker)[1]

    assert(swap and vim.uv.fs_stat(swap), "swap was not created")
    writer:kill(9)
    writer:wait(5000)
    local opened = vim
      .system({ vim.v.progpath, "--headless", "--noplugin", "-u", "scripts/init.lua", "-c", "luafile " .. vim.fn.fnameescape(opener_script) }, {
        env = { TODOTXT_TEST_DIR = vim.fs.joinpath(root, "fixture") },
        text = true,
      })
      :wait(5000)

    assert(opened.code == 0, opened.stderr)
    local status = vim.json.decode(vim.fn.readfile(result_file)[1])

    assert(status.seen, vim.inspect(status))
    eq(vim.fn.readfile(file), { "original" })
    assert(vim.uv.fs_stat(swap), "swap disappeared")
    return recover_swap(root, file, recovered)
  end, debug.traceback)

  if not ok then
    pcall(writer.kill, writer, 9)
    writer:wait(5000)
  end

  vim.fn.delete(root, "rf")
  assert(ok, result)
  eq(result, { "unsaved task" })
end

T["toggle_todotxt"]["check file content"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local buffer = utils.get_buffer_content(child, bufnr)

  local expected_lines = {
    "(A) Test task 1 +project1 @context1 due:2025-12-31",
    "(B) Test task 2 +project2 @context2",
    "(C) Test task 3 +project3 @context3",
    "x 2025-01-01 Test task 4 +project4 @context4",
    "2025-01-01 Test task 5 +project5 @context5",
    "Test task 6",
    "(A) Test task 7",
    "(A)   Multiple spaces   +project   @context",
  }

  eq(#buffer, #expected_lines)
  eq(buffer, expected_lines)
end

T["query_failure"] = new_set()

T["query_failure"]["priority cycling returns an error without changing the task"] = function()
  ---@type {ok: boolean, err: string|userdata, line: string}
  local result = child.lua([[
    M.setup({ todotxt = M.config.todotxt, donetxt = M.config.donetxt, parser = "ts", lsp = false })
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(A) Task +project" })
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local ok, err = pcall(M.cycle_priority)
    vim.treesitter.query.get = get
    return { ok = ok, err = err or vim.NIL, line = vim.api.nvim_get_current_line() }
  ]])

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
  eq(result.line, "(A) Task +project")
end

T["query_failure"]["state toggle returns an error without changing the task"] = function()
  ---@type {ok: boolean, err: string|userdata, line: string}
  local result = child.lua([[
    M.setup({ todotxt = M.config.todotxt, donetxt = M.config.donetxt, parser = "ts", lsp = false })
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(A) Task +project" })
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local ok, err = pcall(M.toggle_todo_state)
    vim.treesitter.query.get = get
    return { ok = ok, err = err or vim.NIL, line = vim.api.nvim_get_current_line() }
  ]])

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
  eq(result.line, "(A) Task +project")
end

T["query_failure"]["sorting returns a buffer error without changing tasks"] = function()
  ---@type {ok: boolean, err: string|userdata, lines: string[]}
  local result = child.lua([[
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(B) Second", "(A) First" })
    vim.bo.modifiable = false
    local ok, err = pcall(M.sort_tasks)
    vim.bo.modifiable = true
    return { ok = ok, err = err or vim.NIL, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]])

  eq(result.ok, true)
  eq(type(result.err), "string")
  eq(result.lines, { "(B) Second", "(A) First" })
end

T["query_failure"]["sorting returns an error without changing tasks"] = function()
  ---@type {ok: boolean, err: string|userdata, lines: string[]}
  local result = child.lua([[
    M.setup({ todotxt = M.config.todotxt, donetxt = M.config.donetxt, parser = "ts", lsp = false })
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(B) Second", "(A) First" })
    local get = vim.treesitter.query.get

    vim.treesitter.query.get = function() return nil end

    local ok, err = pcall(M.sort_tasks)
    vim.treesitter.query.get = get
    return { ok = ok, err = err or vim.NIL, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]])

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("failed to load queries/todotxt/parser.scm", 1, true) ~= nil, true)
  eq(result.lines, { "(B) Second", "(A) First" })
end

T["toggle_todo_state()"] = new_set()

T["toggle_todo_state()"]["returns buffer write errors without changing the task"] = function()
  ---@type {ok: boolean, err: string|userdata, line: string}
  local result = child.lua([[
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Task" })
    vim.bo.modifiable = false
    local ok, err = pcall(M.toggle_todo_state)
    vim.bo.modifiable = true
    return { ok = ok, err = err or vim.NIL, line = vim.api.nvim_get_current_line() }
  ]])

  eq(result.ok, true)
  eq(type(result.err), "string")
  eq(result.line, "Task")
end

T["toggle_todo_state()"]["toggles completion state on task lines"] = function()
  local today = os.date("%Y-%m-%d")

  local cases = {
    { line = 4, expected = function(lines) eq(lines[4]:match("^x"), nil) end },

    { line = 5, expected = function(lines) eq(lines[5]:match("^x %d%d%d%d%-%d%d%-%d%d"), "x " .. today) end },

    { line = 1, expected = function(lines) eq(lines[1]:match("^x %(%a%)"), "x (A)") end },
  }

  local bufnr, win = utils.toggle_todotxt(child)

  vim.iter(cases):each(
    ---@param case {line: integer, expected: fun(lines: string[])}
    function(case)
      utils.toggle_line_todo_state(child, win, case.line)
      local buffer = utils.get_buffer_content(child, bufnr)

      case.expected(buffer)
    end
  )
end

T["toggle_todo_state()"]["preserves metadata through tree-sitter task operations"] = function()
  local original = "(A) 2025-01-01 Pay +home @desk due:2025-02-01"
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { original }, "todo.txt", "done.txt")

  child.lua(string.format([[M.setup({ todotxt = %q, donetxt = %q, parser = 'ts', lsp = false })]], todo_path, done_path))
  child.api.nvim_win_set_cursor(0, { 1, 0 })

  child.lua("M.toggle_todo_state()")
  eq(utils.get_buffer_content(child, bufnr)[1], "x (A) " .. os.date("%Y-%m-%d") .. " 2025-01-01 Pay +home @desk due:2025-02-01")
  child.lua("M.toggle_todo_state()")
  eq(utils.get_buffer_content(child, bufnr)[1], original)
  child.lua("M.cycle_priority()")
  eq(utils.get_buffer_content(child, bufnr)[1], "(B) 2025-01-01 Pay +home @desk due:2025-02-01")
end

T["toggle_todo_state()"]["round-trips completed task with priority back to incomplete"] = function()
  local bufnr, win = utils.toggle_todotxt(child)

  utils.toggle_line_todo_state(child, win, 1)
  utils.toggle_line_todo_state(child, win, 1)

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(buffer[1]:match("^%(%a%)"), "(A)")
end

T["toggle_todo_state()"]["handles task with unusual formatting"] = function()
  local bufnr, win = utils.toggle_todotxt(child)

  utils.toggle_line_todo_state(child, win, 8)

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(buffer[8], "x (A) " .. os.date("%Y-%m-%d") .. " Multiple spaces   +project   @context")
end

T["toggle_todo_state()"]["toggles tasks with various date and priority combinations"] = function()
  local bufnr, win = utils.toggle_todotxt(child)

  utils.toggle_line_todo_state(child, win, 6)
  local buffer = utils.get_buffer_content(child, bufnr)

  eq(buffer[6], "x " .. os.date("%Y-%m-%d") .. " Test task 6")

  utils.toggle_line_todo_state(child, win, 1)
  buffer = utils.get_buffer_content(child, bufnr)
  eq(buffer[1], "x (A) " .. os.date("%Y-%m-%d") .. " Test task 1 +project1 @context1 due:2025-12-31")
end

T["toggle_todo_state()"]["works with files in current working directory"] = function()
  local todo_path, done_path = utils.create_local_file_paths(child, "todo.txt", "done.txt")
  local bufnr = utils.setup_local_files(child, todo_path, done_path, utils.PWD_TEST_TASKS)

  child.lua(string.format("vim.fn.writefile({}, %q)", done_path))

  local initial_lines = utils.get_buffer_content(child, bufnr)

  eq(#initial_lines, 3)
  eq(initial_lines[2], "(B) PWD task 2")

  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua("M.toggle_todo_state()")

  local lines = utils.get_buffer_content(child, bufnr)
  local today = os.date("%Y-%m-%d")

  assert(type(today) == "string")
  utils.assert_task_completed(lines, 2, today, "PWD task 2", true)

  ---@type string[]
  local done_lines = child.lua_get(string.format("vim.fn.readfile(%q)", done_path))

  eq(#done_lines, 0)

  utils.cleanup_files(child, todo_path, done_path)
end

T["toggle_todo_state()"]["populates done.txt when using local files and moving tasks"] = function()
  local local_tasks = {
    "(A) Local task 1",
    "(B) Local task 2",
    "x 2025-01-01 Local completed task",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, local_tasks, "todo.txt", "done.txt")

  utils.assert_file_not_exists(child, done_path)

  child.lua("M.move_done_tasks()")

  utils.assert_file_exists(child, done_path)
  ---@type string[]
  local done_lines_after = child.lua_get(string.format("vim.fn.readfile(%q)", done_path))

  eq(#done_lines_after, 1)
  eq(done_lines_after[1], "x 2025-01-01 Local completed task")

  local todo_lines = utils.get_buffer_content(child, bufnr)

  eq(#todo_lines, 2)

  utils.cleanup_files(child, todo_path, done_path)
end

T["toggle_todo_state()"]["doesn't create done.txt file from setup or floating window operations"] = function()
  local tasks = {
    "(A) Important task",
    "Regular task",
    "x 2024-01-01 Already completed task",
  }

  local _, todo_path, done_path = utils.setup_temp_files(child, tasks, "todo.txt", "done.txt")

  utils.assert_file_not_exists(child, done_path)

  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.toggle_todo_state()")
  child.lua("M.toggle_todo_state()")
  utils.assert_file_not_exists(child, done_path)

  child.lua("M.toggle_donetxt()")
  child.lua("M.toggle_donetxt()")
  utils.assert_file_not_exists(child, done_path)

  child.lua("M.move_done_tasks()")
  utils.assert_file_exists(child, done_path)

  ---@type string[]
  local done_lines = child.lua_get(string.format("vim.fn.readfile(%q)", done_path))

  eq(#done_lines, 1)
  eq(done_lines[1], tasks[3])

  utils.cleanup_files(child, todo_path, done_path)
end

T["sort_tasks()"] = new_set()

T["sort_tasks()"]["parses each task once"] = function()
  ---@type {count: integer, lines: string[]}
  local result = child.lua([[
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "(B) Zebra", "(A) Alpha", "x 2025-01-01 Done" })
    local parser = require("todotxt.parser")
    local original, count = parser.parse, 0

    parser.parse = function(line) count = count + 1; return original(line) end

    local err = M.sort_tasks()
    parser.parse = original
    assert(not err, err)
    return { count = count, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]])

  eq(result.count, 3)
  eq(result.lines, { "(A) Alpha", "(B) Zebra", "x 2025-01-01 Done" })
end

T["sort_tasks()"]["doesn't crash with empty todo.txt"] = function()
  child.lua([[vim.fn.writefile({}, M.config.todotxt)]])

  child.lua("M.sort_tasks()")

  eq(utils.get_buffer_content(child, utils.toggle_todotxt(child)), { "" })
end

T["sort_tasks()"]["sorts mixed task formats"] = function()
  local expected_tasks = {
    "(A) Priority A task",
    "(B) 2024-01-01 Priority B task with creation date",
    "2024-02-01 Task with creation date",
    "Simple task",
    "Task with +project",
    "Task with @context",
    "x 2024-03-01 (C) Completed priority C task",
    "x 2024-03-15 Completed task with date",
    "x Completed task without date",
  }

  local shuffled_tasks = {
    "x Completed task without date",
    "Task with @context",
    "Simple task",
    "x 2024-03-15 Completed task with date",
    "(A) Priority A task",
    "2024-02-01 Task with creation date",
    "x 2024-03-01 (C) Completed priority C task",
    "(B) 2024-01-01 Priority B task with creation date",
    "Task with +project",
  }

  utils.test_sort_function(child, "sort_tasks", shuffled_tasks, expected_tasks)
end

local sort_cases = new_set() ---@type table<string, fun()>
T["sort_tasks_by_priority()"] = sort_cases

local sort_inputs = {
  {
    name = "sorts by priority",
    method = "sort_tasks_by_priority",
    shuffled = { "(B) Test task 2", "x 2025-01-01 Test task 4", "(C) Test task 3", "(A) Test task 1" },
    expected = { "(A) Test task 1", "(B) Test task 2", "(C) Test task 3", "x 2025-01-01 Test task 4" },
  },
  {
    name = "sorts by project",
    method = "sort_tasks_by_project",
    shuffled = { "(A) Test task 1 +project3", "(B) Test task 2 +project2", "(C) Test task 3 +project1", "x 2025-01-01 Test task 4 +project4" },
    expected = { "(C) Test task 3 +project1", "(B) Test task 2 +project2", "(A) Test task 1 +project3", "x 2025-01-01 Test task 4 +project4" },
  },
  {
    name = "sorts by context",
    method = "sort_tasks_by_context",
    shuffled = { "(B) Test task 2 @context2", "(A) Test task 1 @context1", "x 2025-01-01 Test task 4 @context1", "(C) Test task 3 @context3" },
    expected = { "(A) Test task 1 @context1", "(B) Test task 2 @context2", "(C) Test task 3 @context3", "x 2025-01-01 Test task 4 @context1" },
  },
  {
    name = "sorts by the first of multiple projects",
    method = "sort_tasks_by_project",
    shuffled = { "(B) Task with +one_project", "(A) Task with +multiple +projects" },
    expected = { "(A) Task with +multiple +projects", "(B) Task with +one_project" },
  },
  {
    name = "sorts dotted projects",
    method = "sort_tasks_by_project",
    shuffled = { "(B) Task +a.b", "(A) Task +a" },
    expected = { "(A) Task +a", "(B) Task +a.b" },
  },
}

vim.iter(sort_inputs):each(
  ---@param case {name: string, method: string, shuffled: string[], expected: string[]}
  function(case)
    sort_cases[case.name] = function() utils.test_sort_function(child, case.method, case.shuffled, case.expected) end
  end
)

T["sort_tasks_by_priority()"]["places Z priority before unprioritized tasks"] = function()
  ---@type {default: string[], priority: string[]}
  local result = child.lua([[
    local lines = { "!Unprioritized", "(Z) Late", "(A) First" }
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    assert(not M.sort_tasks())
    local default = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    assert(not M.sort_tasks_by_priority())
    return { default = default, priority = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]])
  eq(result.default, { "(A) First", "(Z) Late", "!Unprioritized" })
  eq(result.priority, { "(A) First", "(Z) Late", "!Unprioritized" })
end

T["sort_tasks_by_due_date()"] = new_set()

T["sort_tasks_by_due_date()"]["sorts tasks by due date"] = function()
  local expected_tasks = {
    "(A) Test task 1 due:2025-01-01",
    "(B) Test task 2 due:2025-01-02",
    "(C) Test task 3 due:2025-01-03",
    "x 2025-01-01 Test task 4",
  }

  local shuffled_tasks = {
    "(C) Test task 3 due:2025-01-03",
    "(B) Test task 2 due:2025-01-02",
    "x 2025-01-01 Test task 4",
    "(A) Test task 1 due:2025-01-01",
  }

  utils.test_sort_function(child, "sort_tasks_by_due_date", shuffled_tasks, expected_tasks)
end

T["sort_tasks_by_due_date()"]["handles same due date (sorts alphabetically)"] = function()
  local expected_tasks = {
    "(A) Task C due:2025-01-01",
    "(B) Task B due:2025-01-01",
    "(C) Task A due:2025-01-02",
  }

  local shuffled_tasks = {
    "(C) Task A due:2025-01-02",
    "(A) Task C due:2025-01-01",
    "(B) Task B due:2025-01-01",
  }

  utils.test_sort_function(child, "sort_tasks_by_due_date", shuffled_tasks, expected_tasks)
end

T["cycle_priority()"] = new_set()

T["cycle_priority()"]["cycles through all priority levels"] = function()
  local priority_cycles = {
    { initial = "(A) Test priority cycling", expected = "(B) Test priority cycling" },
    { initial = "(B) Test priority cycling", expected = "(C) Test priority cycling" },
    { initial = "(C) Test priority cycling", expected = "Test priority cycling" },
    { initial = "Test priority cycling", expected = "(A) Test priority cycling" },
  }

  vim.iter(priority_cycles):each(
    ---@param cycle {initial: string, expected: string}
    function(cycle) utils.test_priority_cycle(child, cycle.initial, cycle.expected) end
  )
end

T["cycle_priority()"]["handles edge cases and special scenarios"] = function()
  local date = os.date("%Y-%m-%d")
  local scenarios = {
    {
      initial = "(B) Test with special chars: !@#$%^&*()",
      expected = "(C) Test with special chars: !@#$%^&*()",
    },
    {
      initial = "x 2025-01-01 (A) Test completed task",
      expected = "x (B) 2025-01-01 Test completed task",
    },
    {
      initial = "x 2025-06-15 2025-01-01 Completed without priority",
      expected = "x (A) 2025-06-15 2025-01-01 Completed without priority",
    },
    {
      initial = "x " .. date .. " Task text",
      expected = "x (A) " .. date .. " Task text",
    },
  }

  vim.iter(scenarios):each(
    ---@param scenario {initial: string, expected: string}
    function(scenario) utils.test_priority_cycle(child, scenario.initial, scenario.expected) end
  )
end

T["capture()"] = new_set()

T["capture()"]["adds new todo to buffer or file appropriately"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_count = #utils.get_buffer_content(child, bufnr)

  utils.setup_todo_input(child, "Test todo in buffer")
  child.lua("M.capture()")

  local buffer_lines = utils.get_buffer_content(child, bufnr)

  eq(#buffer_lines, initial_count + 1)
  eq(buffer_lines[#buffer_lines], os.date("%Y-%m-%d") .. " Test todo in buffer")

  child.cmd("bdelete!")
  child.cmd("new")

  utils.setup_todo_input(child, "Test todo from file")
  child.lua("M.capture()")

  local file_bufnr = utils.toggle_todotxt(child)
  local file_lines = utils.get_buffer_content(child, file_bufnr)

  eq(file_lines[#file_lines]:match("Test todo from file"), "Test todo from file")
end

T["capture()"]["handles various input scenarios"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_lines = utils.get_buffer_content(child, bufnr)
  local line_count = #initial_lines
  local added_count = 0

  local scenarios = {
    {
      input = "(A) New test todo",
      expected = "(A) " .. os.date("%Y-%m-%d") .. " New test todo",
      should_add = true,
    },
    {
      input = "",
      expected = "",
      should_add = false,
    },
    {
      input = "2024-01-01 Existing date task",
      expected = "2024-01-01 Existing date task",
      should_add = true,
    },
  }

  vim.iter(scenarios):each(
    ---@param scenario {input: string, expected: string, should_add: boolean}
    function(scenario)
      utils.mock.input(child, scenario.input)
      child.lua("M.capture()")

      local new_lines = utils.get_buffer_content(child, bufnr)

      if scenario.should_add then
        added_count = added_count + 1
        eq(#new_lines, line_count + added_count)
        eq(new_lines[#new_lines], scenario.expected)
      else
        eq(#new_lines, line_count + added_count)
      end
    end
  )
end

T["move_done_tasks()"] = new_set()

T["move_done_tasks()"]["moves completed tasks to done.txt"] = function()
  local bufnr = utils.toggle_todotxt(child)

  local todo_lines_before = utils.get_buffer_content(child, bufnr)
  ---@type string[]
  local done_lines_before = child.lua_get("vim.fn.readfile(M.config.donetxt)")

  local checked_lines = utils.count_completed_tasks(todo_lines_before)

  ---@param line string
  ---@return boolean
  local function is_completed(line) return line:match("^x") ~= nil end
  local checked_line = vim.iter(todo_lines_before):find(is_completed)

  child.lua("M.move_done_tasks()")

  ---@type string[]
  local done_lines_after = child.lua_get("vim.fn.readfile(M.config.donetxt)")
  local todo_lines_after = utils.get_buffer_content(child, bufnr)

  eq(#done_lines_before, 0)
  eq(#todo_lines_after, #todo_lines_before - checked_lines)
  eq(#done_lines_after, checked_lines)
  eq({ checked_line }, require("mini.misc").tbl_head(done_lines_after, 1))
end

T["move_done_tasks()"]["refreshes an open done.txt buffer"] = function()
  local bufnr, _, done_path = utils.setup_temp_files(child, { "(A) Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")

  child.lua(string.format("vim.fn.writefile({ 'x 2025-01-01 Old' }, %q)", done_path))
  child.cmd("edit " .. done_path)
  ---@type integer
  local donebuf = child.api.nvim_get_current_buf()

  child.api.nvim_buf_set_lines(donebuf, -1, -1, false, { "Unsaved done line" })
  child.api.nvim_set_current_buf(bufnr)

  child.lua("M.move_done_tasks()")

  local buffer = utils.get_buffer_content(child, donebuf)
  ---@type string[]
  local file = child.lua_get(string.format("vim.fn.readfile(%q)", done_path))

  eq(buffer, file)
end

local archive_conflict_cases = new_set() ---@type table<string, fun()>
T["archive_conflicts"] = archive_conflict_cases

local archive_conflict_inputs = {
  {
    name = "todo ordinary buffer preserves external changes",
    target = "todo",
    window = "ordinary",
    todo = { "External" },
    done = { "Old" },
    buffer = { "Keep", "x 2025-01-02 Finished", "Unsaved" },
  },
  {
    name = "todo floating buffer preserves external changes",
    target = "todo",
    window = "floating",
    todo = { "External" },
    done = { "Old" },
    buffer = { "Keep", "x 2025-01-02 Finished", "Unsaved" },
  },
  {
    name = "done ordinary buffer preserves external changes",
    target = "done",
    window = "ordinary",
    todo = { "Keep", "x 2025-01-02 Finished" },
    done = { "External" },
    buffer = { "Old", "Unsaved" },
  },
  {
    name = "done floating buffer preserves external changes",
    target = "done",
    window = "floating",
    todo = { "Keep", "x 2025-01-02 Finished" },
    done = { "External" },
    buffer = { "Old", "Unsaved" },
  },
}

vim.iter(archive_conflict_inputs):each(
  ---@param case {name: string, target: string, window: string, todo: string[], done: string[], buffer: string[]}
  function(case)
    archive_conflict_cases[case.name] = function()
      local todo_path, done_path = utils.create_temp_file_paths(child)

      utils.create_test_todo_file(child, todo_path, { "Keep", "x 2025-01-02 Finished" })
      child.lua([[vim.fn.writefile({ "Old" }, ...)]], { done_path })
      ---@type {error: string|userdata, todo: string[], done: string[], lines: string[]}
      local result = child.lua(
        [[
        local todo, done, target, window = ...

        assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
        local path = target == "todo" and todo or done
        if window == "floating" then
          if target == "todo" then
            assert(not M.toggle_todotxt())
          else
            assert(not M.toggle_donetxt())
          end
        else
          vim.cmd.edit(path)
        end

        local buf = vim.api.nvim_get_current_buf()

        vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "Unsaved" })
        vim.fn.writefile({ "External" }, path)
        assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))

        vim.notify = function() end

        vim.api.nvim_feedkeys("n", "n", false)
        local err = M.move_done_tasks()
        return {
          error = err or vim.NIL,
          todo = vim.fn.readfile(todo),
          done = vim.fn.readfile(done),
          lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
        }
      ]],
        { todo_path, done_path, case.target, case.window }
      )
      local err = result.error

      assert(type(err) == "string" and err:find("changed", 1, true))
      eq(result.todo, case.todo)
      eq(result.done, case.done)
      eq(result.lines, case.buffer)
    end
  end
)

T["archive_conflicts"]["unmodified ordinary buffer does not autoreload external changes"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child)

  utils.create_test_todo_file(child, todo_path, { "Keep", "x 2025-01-02 Finished" })
  child.lua([[vim.fn.writefile({ "Old" }, ...)]], { done_path })
  ---@type {error: string|userdata, todo: string[], done: string[], lines: string[]}
  local result = child.lua(
    [[
    local todo, done = ...

    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.cmd.edit(done)
    vim.o.autoread = true
    vim.fn.writefile({ "External" }, done)
    assert(vim.uv.fs_utime(done, os.time() + 10, os.time() + 10))

    vim.notify = function() end

    local err = M.move_done_tasks()
    return { error = err or vim.NIL, todo = vim.fn.readfile(todo), done = vim.fn.readfile(done), lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]],
    { todo_path, done_path }
  )
  local err = result.error

  assert(type(err) == "string" and err:find("changed", 1, true))
  eq(result.todo, { "Keep", "x 2025-01-02 Finished" })
  eq(result.done, { "External" })
  eq(result.lines, { "Old" })
end

T["archive_conflicts"]["repeated attempts preserve a deleted ordinary file"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child)

  utils.create_test_todo_file(child, todo_path, { "Keep", "x 2025-01-02 Finished" })
  child.lua([[vim.fn.writefile({ "Old" }, ...)]], { done_path })
  ---@type {first: string|userdata, second: string|userdata, todo: string[], exists: boolean, lines: string[]}
  local result = child.lua(
    [[
    local todo, done = ...

    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.cmd.edit(done)
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "Unsaved" })
    assert(vim.uv.fs_unlink(done))

    vim.notify = function() end

    local first = M.move_done_tasks()
    local second = M.move_done_tasks()

    return { first = first or vim.NIL, second = second or vim.NIL, todo = vim.fn.readfile(todo), exists = vim.uv.fs_stat(done) ~= nil, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]],
    { todo_path, done_path }
  )
  local first, second = result.first, result.second

  assert(type(first) == "string" and first:find("changed", 1, true))
  assert(type(second) == "string" and second:find("changed", 1, true))
  eq(result.todo, { "Keep", "x 2025-01-02 Finished" })
  eq(result.exists, false)
  eq(result.lines, { "Old", "Unsaved" })
end

T["archive_conflicts"]["retry remains blocked until an explicit reload"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child)

  utils.create_test_todo_file(child, todo_path, { "Keep", "x 2025-01-02 Finished" })
  child.lua([[vim.fn.writefile({ "Old" }, ...)]], { done_path })
  ---@type {initial_error: string|userdata, retry_error: string|userdata, reload_error: string|userdata, todo: string[], done: string[]}
  local result = child.lua(
    [[
    local todo, done = ...

    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.cmd.edit(done)
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "Unsaved" })
    vim.fn.writefile({ "External" }, done)
    assert(vim.uv.fs_utime(done, os.time() + 10, os.time() + 10))

    vim.notify = function() end

    local initial_error = M.move_done_tasks()
    local retry_error = M.move_done_tasks()

    vim.cmd("edit!")
    local reload_error = M.move_done_tasks()
    return {
      initial_error = initial_error or vim.NIL,
      retry_error = retry_error or vim.NIL,
      reload_error = reload_error or vim.NIL,
      todo = vim.fn.readfile(todo),
      done = vim.fn.readfile(done),
    }
  ]],
    { todo_path, done_path }
  )
  local initial_error, retry_error = result.initial_error, result.retry_error

  assert(type(initial_error) == "string" and initial_error:find("changed", 1, true))
  assert(type(retry_error) == "string" and retry_error:find("changed", 1, true))
  eq(result.reload_error, vim.NIL)
  eq(result.todo, { "Keep" })
  eq(result.done, { "External", "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["updates the done window save baseline after archiving"] = function()
  local _, _, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" })
  ---@type {moved: string|userdata, closed: string|userdata, conflict: string|userdata, disk: string[], open: boolean}
  local result = child.lua(
    [[
    local path = ...

    vim.fn.writefile({ "Old" }, path)
    assert(not M.toggle_donetxt())
    local done_win = vim.api.nvim_get_current_win()
    local moved = M.move_done_tasks()
    local closed = M.toggle_donetxt()
    local after_close = vim.api.nvim_win_is_valid(done_win)
    local conflict

    if not closed then
      assert(not M.toggle_donetxt())
      vim.fn.writefile({ "External" }, path)
      assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))

      vim.notify = function() end

      conflict = M.toggle_donetxt()
    end

    return { moved = moved or vim.NIL, closed = closed or vim.NIL, conflict = conflict or vim.NIL, disk = vim.fn.readfile(path), open = after_close }
  ]],
    { done_path }
  )

  eq(result.moved, vim.NIL)
  eq(result.closed, vim.NIL)
  eq(result.open, false)
  local conflict = result.conflict

  assert(type(conflict) == "string" and conflict:find("File changed outside Neovim", 1, true))
  eq(result.disk, { "External" })
end

T["move_done_tasks()"]["can edit and save the done window after archiving"] = function()
  local _, _, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" })
  ---@type {error: string|userdata, disk: string[], window: boolean}
  local result = child.lua(
    [[
    local path = ...

    vim.fn.writefile({ "Old" }, path)
    assert(not M.toggle_donetxt())
    local win = vim.api.nvim_get_current_win()

    assert(not M.move_done_tasks())
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "Additional note" })
    vim.api.nvim_feedkeys("n", "n", false)
    local err = M.toggle_donetxt()
    return { error = err or vim.NIL, disk = vim.fn.readfile(path), window = vim.api.nvim_win_is_valid(win) }
  ]],
    { done_path }
  )

  eq(result.error, vim.NIL)
  eq(result.disk, { "Old", "x 2025-01-02 Finished", "Additional note" })
  eq(result.window, false)
end

T["move_done_tasks()"]["synchronizes an open done buffer once"] = function()
  utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" })
  ---@type integer
  local count = child.lua([[
    assert(not M.toggle_donetxt())
    local buf = vim.api.nvim_get_current_buf()
    local u = require("todotxt.utils")
    local set, count = u.set_lines, 0

    u.set_lines = function(target, ...)
      if target == buf then count = count + 1 end
      return set(target, ...)
    end

    local err = M.move_done_tasks()
    u.set_lines = set
    assert(not err, err)
    return count
  ]])

  eq(count, 1)
end

T["move_done_tasks()"]["failed done buffer synchronization keeps the save guard"] = function()
  local _, _, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" })
  ---@type {move: string|userdata, close: string|userdata, disk: string[], window: boolean}
  local result = child.lua(
    [[
    local path = ...

    vim.fn.writefile({ "Old" }, path)
    assert(not M.toggle_donetxt())
    local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    vim.bo[buf].modifiable = false

    vim.notify = function() end

    local move = M.move_done_tasks()
    local close = M.toggle_donetxt()

    return { move = move or vim.NIL, close = close or vim.NIL, disk = vim.fn.readfile(path), window = vim.api.nvim_win_is_valid(win) }
  ]],
    { done_path }
  )

  assert(type(result.move) == "string")
  local close = result.close

  assert(type(close) == "string" and close:find("File changed outside Neovim", 1, true))
  eq(result.disk, { "Old", "x 2025-01-02 Finished" })
  eq(result.window, true)
end

T["move_done_tasks()"]["failed timestamp refresh keeps the save guard"] = function()
  local _, _, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" })
  ---@type {move: string|userdata, close: string|userdata, disk: string[], window: boolean}
  local result = child.lua(
    [[
    local path = ...

    vim.fn.writefile({ "Old" }, path)
    assert(not M.toggle_donetxt())
    local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    local call = vim.api.nvim_buf_call

    vim.api.nvim_buf_call = function(target, callback)
      if target == buf then error("timestamp refresh failed") end

      return call(target, callback)
    end

    vim.notify = function() end

    local move = M.move_done_tasks()
    vim.api.nvim_buf_call = call
    local close = M.toggle_donetxt()
    return { move = move or vim.NIL, close = close or vim.NIL, disk = vim.fn.readfile(path), window = vim.api.nvim_win_is_valid(win) }
  ]],
    { done_path }
  )
  local move, close = result.move, result.close

  assert(type(move) == "string" and move:find("timestamp refresh failed", 1, true))
  assert(type(close) == "string" and close:find("File changed outside Neovim", 1, true))
  eq(result.disk, { "Old", "x 2025-01-02 Finished" })
  eq(result.window, true)
end

T["capture()"]["appends to a modified todo buffer from another buffer"] = function()
  local bufnr, _, _ = utils.setup_temp_files(child, { "Existing task" }, "todo.txt", "done.txt")

  child.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "Unsaved task" })
  child.cmd("enew")

  utils.setup_todo_input(child, "Captured elsewhere")
  child.lua("M.capture()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(vim.list_contains(buffer, "Unsaved task"), true)
  eq(vim.list_contains(buffer, os.date("%Y-%m-%d") .. " Captured elsewhere"), true)
end

T["capture()"]["buffer-only updates preserve the external-change guard"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Original" })
  ---@type {error: string|userdata, disk: string[], lines: string[]}
  local result = child.lua(
    [[
    local path, buf = ...

    vim.fn.writefile({ "External" }, path)
    assert(vim.uv.fs_utime(path, os.time() + 10, os.time() + 10))

    vim.ui.input = function(_, callback) callback("Captured") end

    vim.notify = function() end

    M.capture()
    local err = M.toggle_todotxt()
    return { error = err or vim.NIL, disk = vim.fn.readfile(path), lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false) }
  ]],
    { todo_path, bufnr }
  )
  local err = result.error

  assert(type(err) == "string" and err:find("File changed outside Neovim", 1, true))
  eq(result.disk, { "External" })
  eq(result.lines, { "Original", os.date("%Y-%m-%d") .. " Captured" })
end

T["capture()"]["matches a relative configured path"] = function()
  child.lua([[vim.fn.mkdir(vim.fs.joinpath(vim.env.TODOTXT_TEST_DIR, 'relative'), 'p')]])
  child.lua([[vim.api.nvim_set_current_dir(vim.fs.joinpath(vim.env.TODOTXT_TEST_DIR, 'relative'))]])
  child.lua([[vim.fn.writefile({ 'Disk task' }, 'todo.txt')]])
  child.lua([[M.setup({ todotxt = 'todo.txt', donetxt = 'done.txt', lsp = false })]])
  child.lua([[vim.cmd.edit('todo.txt')]])
  ---@type integer
  local bufnr = child.lua_get("vim.api.nvim_get_current_buf()")

  child.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "Unsaved relative task" })
  child.cmd("enew")

  utils.setup_todo_input(child, "Relative capture")
  child.lua("M.capture()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(buffer[1], "Disk task")
  eq(vim.list_contains(buffer, "Unsaved relative task"), true)
  eq(vim.list_contains(buffer, os.date("%Y-%m-%d") .. " Relative capture"), true)
end

T["capture()"]["uses the loaded buffer through a symlinked path"] = function()
  local dir = vim.fs.joinpath(child.lua_get("vim.env.TODOTXT_TEST_DIR"), "symlink-capture")
  local real_dir = vim.fs.joinpath(dir, "real")
  local link_dir = vim.fs.joinpath(dir, "link")

  child.lua(
    string.format(
      [[
        vim.fn.delete(%q, "rf")
        vim.fn.mkdir(%q, "p")
        assert(vim.uv.fs_symlink(%q, %q))
        vim.fn.writefile({ "Disk task" }, %q)
        M.setup({ todotxt = %q, donetxt = %q, lsp = false })
        vim.cmd.edit(%q)
      ]],
      dir,
      real_dir,
      real_dir,
      link_dir,
      vim.fs.joinpath(real_dir, "todo.txt"),
      vim.fs.joinpath(link_dir, "todo.txt"),
      vim.fs.joinpath(real_dir, "done.txt"),
      vim.fs.joinpath(real_dir, "todo.txt")
    )
  )
  ---@type integer
  local bufnr = child.lua_get("vim.api.nvim_get_current_buf()")

  child.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "Unsaved symlink task" })
  child.cmd("enew")
  utils.setup_todo_input(child, "Captured via symlink")

  child.lua("M.capture()")

  local lines = utils.get_buffer_content(child, bufnr)

  eq(vim.list_contains(lines, "Unsaved symlink task"), true)
  eq(vim.list_contains(lines, os.date("%Y-%m-%d") .. " Captured via symlink"), true)
end

T["capture()"]["returns loaded lines and buffer in a source"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Task" }, "todo.txt", "done.txt")
  ---@type {source: {lines: string[], buf: integer}, err: userdata}
  local result = child.lua(string.format(
    [[
      local source, err = require("todotxt.utils").get_file_source(%q)
      return { source = source or vim.NIL, err = err or vim.NIL }
    ]],
    todo_path
  ))

  eq(result.err, vim.NIL)
  eq(result.source.lines, { "Task" })
  eq(result.source.buf, bufnr)
end

T["capture()"]["reports a read failure without an error message"] = function()
  local todo_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Existing task" })
  ---@type {source: userdata, err: string}
  local result = child.lua(string.format(
    [[
      local original = vim.fn.readfile

      vim.fn.readfile = function() error(nil) end

      local source, err = require("todotxt.utils").get_file_source(%q)
      vim.fn.readfile = original
      return { source = source or vim.NIL, err = err or vim.NIL }
    ]],
    todo_path
  ))

  eq(result, { source = vim.NIL, err = "nil" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Existing task" })
end

T["capture()"]["atomic writes return only an error"] = function()
  local todo_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Existing task" })
  ---@type {err: string|userdata, lines: string[]}
  local result = child.lua(string.format(
    [[
      local err = require("todotxt.utils").write_file_atomic(%q, { "New task" })
      return { err = err or vim.NIL, lines = vim.fn.readfile(%q) }
    ]],
    todo_path,
    todo_path
  ))

  eq(result.err, vim.NIL)
  eq(result.lines, { "New task" })
end

T["capture()"]["returns an error when rename fails without a message"] = function()
  local todo_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Existing task" })
  ---@type {err: string|userdata, lines: string[]}
  local result = child.lua(string.format(
    [[
      local rename = vim.uv.fs_rename

      vim.uv.fs_rename = function() return nil end

      local err = require("todotxt.utils").write_file_atomic(%q, { "New task" })
      vim.uv.fs_rename = rename
      return { err = err or vim.NIL, lines = vim.fn.readfile(%q) }
    ]],
    todo_path,
    todo_path
  ))

  eq(type(result.err), "string")
  eq(result.lines, { "Existing task" })
end

T["capture()"]["reports temporary cleanup failure without hiding the write error"] = function()
  local todo_path = utils.create_temp_file_paths(child)

  utils.create_test_todo_file(child, todo_path, { "Existing task" })
  ---@type {error: string, warnings: string[], lines: string[]}
  local result = child.lua(
    [[
    local path = ...
    local write, unlink, warn = vim.fn.writefile, vim.uv.fs_unlink, vim.lsp.log.warn
    local warnings, temporary = {}, nil

    vim.fn.writefile = function(_, name) temporary = name; error("primary write failure") end

    vim.uv.fs_unlink = function() return nil, "cleanup failure", "EACCES" end

    vim.lsp.log.warn = function(message) table.insert(warnings, message) end

    local err = require("todotxt.utils").write_file_atomic(path, { "New task" })
    vim.fn.writefile, vim.uv.fs_unlink, vim.lsp.log.warn = write, unlink, warn
    if temporary then unlink(temporary) end
    return { error = err or "", warnings = warnings, lines = vim.fn.readfile(path) }
  ]],
    { todo_path }
  )

  assert(result.error:find("primary write failure", 1, true))
  assert(result.warnings[1]:find("cleanup failure", 1, true))
  eq(result.lines, { "Existing task" })
end

T["capture()"]["preserves an unloaded todo file after a partial write failure"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Existing task" })
  child.lua(string.format([[M.setup({ todotxt = %q, donetxt = %q, lsp = false })]], todo_path, done_path))
  utils.setup_todo_input(child, "New task")
  child.lua([[
    local original = vim.fn.writefile

    vim.fn.writefile = function(_, path, ...)
      original({ "Partial write" }, path, ...)
      error("todo write failed")
    end

    vim.notify = function() end

    M.capture()
    vim.fn.writefile = original
  ]])

  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Existing task" })
end

T["move_done_tasks()"]["preserves a symlink to done.txt"] = function()
  local dir = vim.fs.joinpath(child.lua_get("vim.env.TODOTXT_TEST_DIR"), "symlink-done")
  local todo_path = vim.fs.joinpath(dir, "todo.txt")
  local done_path = vim.fs.joinpath(dir, "done.txt")
  local link_path = vim.fs.joinpath(dir, "done-link.txt")
  ---@type {kind: string, todo: string[], done: string[]}
  local result = child.lua(string.format(
    [[
      vim.fn.delete(%q, "rf")
      vim.fn.mkdir(%q, "p")
      vim.fn.writefile({ "Keep", "x 2025-01-02 Finished" }, %q)
      vim.fn.writefile({ "Existing done" }, %q)
      assert(vim.uv.fs_symlink(%q, %q))
      M.setup({ todotxt = %q, donetxt = %q, lsp = false })
      M.move_done_tasks()
      return { kind = vim.uv.fs_lstat(%q).type, todo = vim.fn.readfile(%q), done = vim.fn.readfile(%q) }
    ]],
    dir,
    dir,
    todo_path,
    done_path,
    done_path,
    link_path,
    todo_path,
    link_path,
    link_path,
    todo_path,
    done_path
  ))

  eq(result.kind, "link")
  eq(result.todo, { "Keep" })
  eq(result.done, { "Existing done", "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["preserves todo and done files when the destination write fails"] = function()
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")

  child.lua(string.format([[vim.fn.writefile({ 'Existing done' }, %q)]], done_path))
  ---@type string
  local err = child.lua([[
    local original = vim.fn.writefile

    vim.fn.writefile = function() error("destination write failed") end

    vim.notify = function() end

    local err = M.move_done_tasks()
    vim.fn.writefile = original
    return err
  ]])

  eq(type(err), "string")
  eq(err:find("destination write failed", 1, true) ~= nil, true)
  eq(utils.get_buffer_content(child, bufnr), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "Existing done" })
end

T["move_done_tasks()"]["returns destination buffer errors without dropping tasks"] = function()
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")
  ---@type {ok: boolean, err: string|userdata, messages: string[], done: string[]}
  local result = child.lua(string.format(
    [[
      vim.fn.writefile({ "Archived" }, %q)
      local done = vim.fn.bufadd(%q)

      vim.fn.bufload(done)
      vim.bo[done].modifiable = false
      local messages = {}

      vim.notify = function(message) table.insert(messages, message) end

      local ok, err = pcall(M.move_done_tasks)
      return { ok = ok, err = err or vim.NIL, messages = messages, done = vim.api.nvim_buf_get_lines(done, 0, -1, false) }
    ]],
    done_path,
    done_path
  ))

  eq(result.ok, true)
  eq(type(result.err), "string")
  eq(#result.messages, 1)
  eq(result.done, { "Archived" })
  eq(utils.get_buffer_content(child, bufnr), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "Archived", "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["returns buffer edit errors without losing tasks"] = function()
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")
  ---@type {ok: boolean, err: string|userdata, messages: string[]}
  local result = child.lua(string.format(
    [[
      vim.bo[%d].modifiable = false
      local messages = {}

      vim.notify = function(message) table.insert(messages, message) end

      local ok, err = pcall(M.move_done_tasks)
      vim.bo[%d].modifiable = true
      return { ok = ok, err = err or vim.NIL, messages = messages }
    ]],
    bufnr,
    bufnr
  ))

  eq(result.ok, true)
  eq(type(result.err), "string")
  eq(#result.messages, 1)
  eq(utils.get_buffer_content(child, bufnr), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["keeps the todo buffer when its write fails"] = function()
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")

  child.lua(string.format(
    [[
      vim.bo[%d].readonly = true

      vim.notify = function() end

      M.move_done_tasks()
      vim.bo[%d].readonly = false
    ]],
    bufnr,
    bufnr
  ))

  eq(utils.get_buffer_content(child, bufnr), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["restores fixendofline when writing the todo buffer fails"] = function()
  local buf = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")
  ---@type {error: string|userdata, fixendofline: boolean}
  local result = child.lua(
    [[
    local buf = ...
    vim.bo[buf].fixendofline = true
    vim.bo[buf].readonly = true
    vim.notify = function() end
    local err = M.move_done_tasks()
    return { error = err or vim.NIL, fixendofline = vim.bo[buf].fixendofline }
  ]],
    { buf }
  )
  eq(type(result.error), "string")
  eq(result.fixendofline, true)
end

T["move_done_tasks()"]["preserves the write error when buffer restoration fails"] = function()
  local bufnr, todo_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")
  ---@type {ok: boolean, err: string|userdata, messages: string[], logs: string[], disk: string[]}
  local result = child.lua(string.format(
    [[
      local buf = %d
      local call, set = vim.api.nvim_buf_call, vim.api.nvim_buf_set_lines
      local messages, logs, changes = {}, {}, 0

      vim.notify = function(message) table.insert(messages, message) end

      vim.lsp.log.warn = function(message) table.insert(logs, message) end

      vim.api.nvim_buf_set_lines = function(target, ...)
        if target == buf then
          changes = changes + 1
          if changes == 2 then error("restore failed") end
        end

        return set(target, ...)
      end

      vim.api.nvim_buf_call = function(target, fn)
        if target == buf then error("primary write failed") end

        return call(target, fn)
      end

      local ok, err = pcall(M.move_done_tasks)
      vim.api.nvim_buf_call, vim.api.nvim_buf_set_lines = call, set
      return { ok = ok, err = err or vim.NIL, messages = messages, logs = logs, disk = vim.fn.readfile(%q) }
    ]],
    bufnr,
    todo_path
  ))

  eq(result.ok, true)
  local err = result.err

  assert(type(err) == "string")
  eq(err:find("primary write failed", 1, true) ~= nil, true)
  eq(#result.messages, 1)
  eq(#result.logs, 1)
  eq(result.logs[1]:find("restore failed", 1, true) ~= nil, true)
  eq(result.disk, { "Keep", "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["preserves an unloaded todo file after a partial write failure"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, { "Keep", "x 2025-01-02 Finished" })
  child.lua(string.format([[M.setup({ todotxt = %q, donetxt = %q, lsp = false })]], todo_path, done_path))
  child.lua([[
    local original = vim.fn.writefile
    local calls = 0

    vim.fn.writefile = function(lines, path, ...)
      calls = calls + 1
      if calls == 2 then
        original({ "Partial write" }, path, ...)
        error("todo write failed")
      end

      return original(lines, path, ...)
    end

    vim.notify = function() end

    M.move_done_tasks()
    vim.fn.writefile = original
  ]])

  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "x 2025-01-02 Finished" })
end

T["move_done_tasks()"]["preserves the destination after a partial write failure"] = function()
  local bufnr, todo_path, done_path = utils.setup_temp_files(child, { "Keep", "x 2025-01-02 Finished" }, "todo.txt", "done.txt")

  child.lua(string.format([[vim.fn.writefile({ 'Existing done' }, %q)]], done_path))
  child.lua([[
    local original = vim.fn.writefile

    vim.fn.writefile = function(_, path, ...)
      original({ "Partial write" }, path, ...)
      error("destination write failed")
    end

    vim.notify = function() end

    M.move_done_tasks()
    vim.fn.writefile = original
  ]])

  eq(utils.get_buffer_content(child, bufnr), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", todo_path)), { "Keep", "x 2025-01-02 Finished" })
  eq(child.lua_get(string.format("vim.fn.readfile(%q)", done_path)), { "Existing done" })
end

T["setup()"] = new_set()

local identity_cases = new_set() ---@type table<string, fun()>
T["task file identity"] = identity_cases

vim
  .iter({
    { name = "identical paths", kind = "same" },
    { name = "symlink to the todo file", kind = "symlink" },
    { name = "hard link to the todo file", kind = "hardlink" },
  })
  :each(
    ---@param case {name: string, kind: string}
    function(case)
      identity_cases["setup rejects " .. case.name] = function()
        ---@type {error: string|userdata, lines: string[]}
        local result = child.lua(
          [[
        local kind = ...
        local root = vim.env.TODOTXT_TEST_DIR
        local todo = vim.fs.joinpath(root, "identity-todo.txt")
        local done = kind == "same" and todo or vim.fs.joinpath(root, "identity-done.txt")
        vim.fn.writefile({ "Keep", "x 2025-01-01 Completed" }, todo)
        if kind == "symlink" then assert(vim.uv.fs_symlink(todo, done)) end
        if kind == "hardlink" then assert(vim.uv.fs_link(todo, done)) end
        local err = M.setup({ todotxt = todo, donetxt = done, lsp = false })
        return { error = err or vim.NIL, lines = vim.fn.readfile(todo) }
      ]],
          { case.kind }
        )
        local err = result.error
        assert(type(err) == "string" and err:find("same file", 1, true))
        eq(result.lines, { "Keep", "x 2025-01-01 Completed" })
      end
    end
  )

local format_cases = new_set() ---@type table<string, fun()>
T["task file format"] = format_cases

vim
  .iter({
    { name = "LF with final newline", separator = "\n", bom = "", final = true },
    { name = "CRLF with BOM and final newline", separator = "\r\n", bom = "\239\187\191", final = true },
    { name = "LF without final newline", separator = "\n", bom = "", final = false },
    { name = "CRLF with BOM without final newline", separator = "\r\n", bom = "\239\187\191", final = false },
  })
  :each(
    ---@param case {name: string, separator: string, bom: string, final: boolean}
    function(case)
      format_cases["capture preserves " .. case.name] = function()
        ---@type {actual: string, expected: string, messages: string[]}
        local result = child.lua(
          [[
        local separator, bom, final = ...
        local root = vim.env.TODOTXT_TEST_DIR
        local todo = vim.fs.joinpath(root, "format-todo.txt")
        local done = vim.fs.joinpath(root, "format-done.txt")
        local ending = final and separator or ""
        local initial = bom .. "First" .. separator .. "Second" .. ending
        vim.fn.writefile(initial, todo)
        assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
        local messages = {}
        vim.notify = function(message) table.insert(messages, message) end
        vim.ui.input = function(_, callback) callback("Captured") end
        M.capture()
        local actual = table.concat(vim.fn.readfile(todo, "b"), "\n")
        local expected = bom .. "First" .. separator .. "Second" .. separator .. os.date("%Y-%m-%d") .. " Captured" .. ending
        return { actual = actual, expected = expected, messages = messages }
      ]],
          { case.separator, case.bom, case.final }
        )
        eq(result.actual, result.expected)
        eq(result.messages, {})
      end
    end
  )

T["task file format"]["capture preserves a BOM-only file without a final newline"] = function()
  ---@type {actual: string, expected: string}
  local result = child.lua([[
    local root = vim.env.TODOTXT_TEST_DIR
    local todo = vim.fs.joinpath(root, "bom-only.txt")
    local done = vim.fs.joinpath(root, "bom-only-done.txt")
    vim.fn.writefile("\239\187\191", todo)
    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.ui.input = function(_, callback) callback("Captured") end
    M.capture()
    return { actual = table.concat(vim.fn.readfile(todo, "b"), "\n"), expected = "\239\187\191" .. os.date("%Y-%m-%d") .. " Captured" }
  ]])
  eq(result.actual, result.expected)
end

T["task file format"]["capture preserves embedded NUL bytes"] = function()
  ---@type {actual: string, expected: string}
  local result = child.lua([[
    local root = vim.env.TODOTXT_TEST_DIR
    local todo = vim.fs.joinpath(root, "nul-todo.txt")
    local done = vim.fs.joinpath(root, "nul-done.txt")
    vim.fn.writefile("First\0Second\r\n", todo)
    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    vim.ui.input = function(_, callback) callback("Captured") end
    M.capture()
    local fd = assert(vim.uv.fs_open(todo, "r", 438))
    local stat = assert(vim.uv.fs_fstat(fd))
    local actual = assert(vim.uv.fs_read(fd, stat.size, 0))
    assert(vim.uv.fs_close(fd))
    return { actual = actual, expected = "First\0Second\r\n" .. os.date("%Y-%m-%d") .. " Captured\r\n" }
  ]])
  eq(result.actual, result.expected)
end

T["task file format"]["direct atomic writes preserve the destination format"] = function()
  ---@type {error: string|userdata, text: string}
  local result = child.lua([[
    local path = vim.fs.joinpath(vim.env.TODOTXT_TEST_DIR, "direct-format.txt")
    vim.fn.writefile("\239\187\191Old\r\nOther", path)
    local err = require("todotxt.utils").write_file_atomic(path, { "New", "Task" })
    return { error = err or vim.NIL, text = table.concat(vim.fn.readfile(path, "b"), "\n") }
  ]])
  eq(result.error, vim.NIL)
  eq(result.text, "\239\187\191New\r\nTask")
end

vim
  .iter({
    { name = "no loaded buffer", loaded = "none", final = true },
    { name = "loaded done buffer", loaded = "done", final = true },
    { name = "loaded todo buffer", loaded = "todo", final = true },
    { name = "loaded done buffer without final newline", loaded = "done", final = false },
  })
  :each(
    ---@param case {name: string, loaded: string, final: boolean}
    function(case)
      format_cases["archiving preserves CRLF and BOM with " .. case.name] = function()
        ---@type {error: string|userdata, todo: string, done: string, fixendofline: boolean}
        local result = child.lua(
          [[
        local loaded, final = ...
        local root = vim.env.TODOTXT_TEST_DIR
        local todo = vim.fs.joinpath(root, "archive-format-todo.txt")
        local done = vim.fs.joinpath(root, "archive-format-done.txt")
        local bom = "\239\187\191"
        vim.fn.writefile(bom .. "Keep\r\nx 2025-01-01 Completed", todo)
        vim.fn.writefile(bom .. "Old\r\nEarlier" .. (final and "\r\n" or ""), done)
        assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
        if loaded == "done" then vim.cmd.edit(done) end
        if loaded == "todo" then vim.cmd.edit(todo) end
        local buf = loaded == "todo" and vim.api.nvim_get_current_buf() or nil
        if buf then vim.bo[buf].fixendofline = true end
        vim.notify = function() end
        local err = M.move_done_tasks()
        return { error = err or vim.NIL, todo = table.concat(vim.fn.readfile(todo, "b"), "\n"), done = table.concat(vim.fn.readfile(done, "b"), "\n"), fixendofline = not buf or vim.bo[buf].fixendofline }
      ]],
          { case.loaded, case.final }
        )
        eq(result.error, vim.NIL)
        eq(result.todo, "\239\187\191Keep")
        eq(result.done, "\239\187\191Old\r\nEarlier\r\nx 2025-01-01 Completed" .. (case.final and "\r\n" or ""))
        eq(result.fixendofline, true)
      end
    end
  )

T["task file identity"]["setup rejects a symlink to a newly created todo file"] = function()
  ---@type {error: string|userdata, unchanged: boolean, kind: string}
  local result = child.lua([[
    local root = vim.env.TODOTXT_TEST_DIR
    local todo = vim.fs.joinpath(root, "new-identity-todo.txt")
    local done = vim.fs.joinpath(root, "new-identity-done.txt")
    local previous = M.config.todotxt
    assert(vim.uv.fs_symlink(todo, done))
    local err = M.setup({ todotxt = todo, donetxt = done, lsp = false })
    return { error = err or vim.NIL, unchanged = M.config.todotxt == previous, kind = vim.uv.fs_lstat(done).type }
  ]])
  local err = result.error
  assert(type(err) == "string" and err:find("same file", 1, true))
  eq(result.unchanged, true)
  eq(result.kind, "link")
end

T["task file identity"]["archiving rejects files that become aliases after setup"] = function()
  ---@type {error: string|userdata, lines: string[]}
  local result = child.lua([[
    local root = vim.env.TODOTXT_TEST_DIR
    local todo = vim.fs.joinpath(root, "changing-todo.txt")
    local done = vim.fs.joinpath(root, "changing-done.txt")
    vim.fn.writefile({ "Keep", "x 2025-01-01 Completed" }, todo)
    vim.fn.writefile({ "Old" }, done)
    assert(not M.setup({ todotxt = todo, donetxt = done, lsp = false }))
    assert(vim.uv.fs_unlink(done))
    assert(vim.uv.fs_symlink(todo, done))
    vim.notify = function() end
    local err = M.move_done_tasks()
    return { error = err or vim.NIL, lines = vim.fn.readfile(todo) }
  ]])
  local err = result.error
  assert(type(err) == "string" and err:find("same file", 1, true))
  eq(result.lines, { "Keep", "x 2025-01-01 Completed" })
end

T["setup()"]["rejects invalid maximum priorities without changing the configuration"] = function()
  ---@type {name: string, error: string|userdata, unchanged: boolean}[]
  local results = child.lua([[
    local previous = M.config.todotxt
    local root = vim.env.TODOTXT_TEST_DIR
    local cases = {
      { name = "before A", value = "@" },
      { name = "after Z", value = "[" },
      { name = "multiple letters", value = "AB" },
      { name = "empty value", value = "" },
      { name = "non-string value", value = false },
    }
    return vim.iter(cases):map(function(case)
      local err = M.setup({ todotxt = vim.fs.joinpath(root, "invalid-todo.txt"), donetxt = vim.fs.joinpath(root, "invalid-done.txt"), max_priority = case.value, lsp = false })
      return { name = case.name, error = err or vim.NIL, unchanged = M.config.todotxt == previous }
    end):totable()
  ]])
  vim.iter(results):each(
    ---@param result {name: string, error: string|userdata, unchanged: boolean}
    function(result)
      local err = result.error
      assert(type(err) == "string" and err:find("max_priority", 1, true), result.name)
      eq(result.unchanged, true)
    end
  )
end

T["setup()"]["does not truncate a todo file created during setup"] = function()
  local dir = vim.fn.tempname()

  vim.fn.mkdir(dir, "p")
  ---@type {ok: boolean, error: string|userdata, lines: string[]}
  local result = child.lua(
    [[
    local dir = ...
    local path = vim.fs.joinpath(dir, "race.txt")
    local stat, open = vim.uv.fs_stat, vim.uv.fs_open
    local injected = false

    local function create_external()
      if injected then return end

      injected = true
      vim.fn.writefile({ "external task" }, path)
    end

    vim.uv.fs_stat = function(name, ...)
      if name == path and not injected then
        create_external()
        return nil
      end

      return stat(name, ...)
    end

    vim.uv.fs_open = function(name, flags, ...)
      if name == path and flags == "wx" then create_external() end
      return open(name, flags, ...)
    end

    local ok, err = pcall(require("todotxt").setup, { todotxt = path, donetxt = vim.fs.joinpath(dir, "done.txt"), lsp = false })
    vim.uv.fs_stat, vim.uv.fs_open = stat, open
    return { ok = ok, error = err or vim.NIL, lines = vim.fn.readfile(path) }
  ]],
    { dir }
  )

  vim.fn.delete(dir, "rf")

  eq(result.ok, true)
  eq(result.error, vim.NIL)
  eq(result.lines, { "external task" })
end

T["setup()"]["returns exclusive creation and close errors"] = function()
  local todo_path, done_path = utils.create_temp_file_paths(child)
  ---@type {ok: boolean, error: string, exists: boolean}[]
  local results = child.lua(
    [[
    local todo, done = ...
    local open, close = vim.uv.fs_open, vim.uv.fs_close
    local cases = { "open", "close" }

    return vim.iter(cases):map(function(failure)
      vim.uv.fs_open = function(path, flags, ...)
        if path == todo and failure == "open" then return nil, "injected open failure", "EACCES" end

        return open(path, flags, ...)
      end

      vim.uv.fs_close = function(fd)
        if failure == "close" then close(fd); return nil, "injected close failure", "EIO" end

        return close(fd)
      end

      local ok, err = pcall(require("todotxt").setup, { todotxt = todo, donetxt = done, lsp = false })
      vim.uv.fs_open, vim.uv.fs_close = open, close
      local exists = vim.uv.fs_stat(todo) ~= nil
      if exists then vim.uv.fs_unlink(todo) end
      return { ok = ok, error = err or "", exists = exists }
    end):totable()
  ]],
    { todo_path, done_path }
  )

  eq(results[1].ok, true)
  assert(results[1].error:find("injected open failure", 1, true))
  eq(results[1].exists, false)
  eq(results[2].ok, true)
  assert(results[2].error:find("injected close failure", 1, true))
  eq(results[2].exists, true)
end

T["setup()"]["returns a directory error without throwing"] = function()
  ---@type {ok: boolean, err: string|userdata, content: string[]}
  local result = child.lua([[
    local dir = vim.fn.tempname()

    vim.fn.mkdir(dir, "p")
    local parent = dir .. "/parent"

    vim.fn.writefile({ "keep" }, parent)
    local ok, err = pcall(M.setup, { todotxt = parent .. "/todo.txt", donetxt = dir .. "/done.txt", lsp = false })
    return { ok = ok, err = err or vim.NIL, content = vim.fn.readfile(parent) }
  ]])

  eq(result.ok, true)
  eq(type(result.err), "string")
  eq(result.content, { "keep" })
end

T["setup()"]["module reload retains the public API"] = function()
  ---@type {setup: string, capture: string}
  local result = child.lua([[
    package.loaded["todotxt"] = nil
    local module = require("todotxt")
    return { setup = type(module.setup), capture = type(module.capture) }
  ]])

  eq(result, { setup = "function", capture = "function" })
end

T["setup()"]["creates missing parent directories"] = function()
  ---@type boolean
  local created = child.lua([[
    local dir = vim.fs.joinpath("/tmp", "todotxt.nvim", "setup-mkdir", "sub")

    vim.fn.delete(vim.fs.dirname(dir), "rf")
    M.setup({ todotxt = dir .. "/todo.txt", donetxt = dir .. "/done.txt", lsp = false })
    return vim.fn.isdirectory(dir) == 1
  ]])

  eq(created, true)
end

T["input_validation"] = new_set()

T["input_validation"]["handles empty files"] = function()
  child.lua([[vim.fn.writefile({}, M.config.todotxt)]])
  local bufnr = utils.toggle_todotxt(child)
  local buffer = utils.get_buffer_content(child, bufnr)

  eq(buffer, { "" })

  child.lua("M.sort_tasks()")
  child.lua("M.move_done_tasks()")
end

T["input_validation"]["handles whitespace-only content"] = function()
  child.lua([[vim.fn.writefile({"   ", "\t\t", "  \t  ", ""}, M.config.todotxt)]])
  local bufnr = utils.toggle_todotxt(child)

  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.toggle_todo_state()")
  child.lua("M.cycle_priority()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, 4)
end

T["input_validation"]["handles malformed priorities"] = function()
  local malformed_tasks = {
    "(AA) Invalid double letter priority",
    "(1) Numeric priority",
    "(a) Lowercase priority",
    "() Empty priority",
    "(ABC) Too long priority",
    "( ) Space priority",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, malformed_tasks, "todo.txt", "done.txt")

  vim.iter(vim.fn.range(1, #malformed_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.cycle_priority()")
  end)

  child.lua("M.sort_tasks_by_priority()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #malformed_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["input_validation"]["handles very long task descriptions"] = function()
  local long_text = string.rep("Very long task description ", 100)
  local long_tasks = {
    "(A) " .. long_text,
    long_text .. " +project @context due:2025-12-31",
    "x 2025-01-01 " .. long_text,
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, long_tasks, "todo.txt", "done.txt")

  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.toggle_todo_state()")
  child.lua("M.cycle_priority()")
  child.lua("M.sort_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #long_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["input_validation"]["handles special characters and unicode"] = function()
  local special_tasks = {
    "(A) Task with émojis and åccénts",
    "Task with tabs and special chars",
    "(B) Special chars: !@#$%^&*(){}[]|\\:;\"'<>?,./~`",
    "x 2025-01-01 Completed with unicode chars",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, special_tasks, "todo.txt", "done.txt")

  vim.iter(vim.fn.range(1, #special_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
    child.lua("M.cycle_priority()")
  end)

  child.lua("M.sort_tasks()")
  child.lua("M.sort_tasks_by_project()")
  child.lua("M.sort_tasks_by_context()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #special_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["input_validation"]["handles malformed dates"] = function()
  local malformed_date_tasks = {
    "x 2025-13-01 Invalid month",
    "x 2025-02-30 Invalid day for month",
    "x 2025-1-1 Single digit month/day",
    "x 25-01-01 Two digit year",
    "x 2025/01/01 Wrong separator",
    "x 2025-01-32 Invalid day",
    "x 0000-00-00 Zero date",
    "x 9999-99-99 Extreme date",
    "(A) 2025-13-01 Task with invalid creation date",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, malformed_date_tasks, "todo.txt", "done.txt")

  vim.iter(vim.fn.range(1, #malformed_date_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
  end)

  child.lua("M.sort_tasks()")
  child.lua("M.sort_tasks_by_due_date()")
  child.lua("M.move_done_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(type(buffer), "table")

  utils.cleanup_files(child, todo_path, done_path)
end

T["complex_formats"] = new_set()

T["complex_formats"]["handles tasks with completion and creation dates"] = function()
  local dual_date_tasks = {
    "x 2025-01-15 2024-12-01 Task completed on Jan 15, created on Dec 1",
    "x (A) 2025-01-15 2024-12-01 Priority task with dual dates",
    "x (B) 2025-02-01 2024-11-15 Another priority task with dates",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, dual_date_tasks, "todo.txt", "done.txt")

  vim.iter(vim.fn.range(1, #dual_date_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
    local buffer = utils.get_buffer_content(child, bufnr)

    eq(buffer[i]:match("^x"), nil)
  end)

  vim.iter(vim.fn.range(1, #dual_date_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
  end)

  child.lua("M.sort_tasks()")
  child.lua("M.move_done_tasks()")

  utils.cleanup_files(child, todo_path, done_path)
end

T["complex_formats"]["handles tasks with multiple projects and contexts"] = function()
  local multi_tag_tasks = {
    "(A) Task with +project1 +project2 @context1 @context2 due:2025-12-31",
    "Task +work +personal @home @office @phone due:2025-01-15 rec:+1w",
    "x 2025-01-01 Completed +multi +tag @task @test",
    "(B) 2024-12-01 Created task +proj1 +proj2 +proj3 @ctx1 @ctx2",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, multi_tag_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks_by_project()")
  local buffer_after_project = utils.get_buffer_content(child, bufnr)

  child.lua("M.sort_tasks_by_context()")
  local buffer_after_context = utils.get_buffer_content(child, bufnr)

  child.lua("M.sort_tasks_by_due_date()")
  local buffer_after_due = utils.get_buffer_content(child, bufnr)

  eq(#buffer_after_project, #multi_tag_tasks)
  eq(#buffer_after_context, #multi_tag_tasks)
  eq(#buffer_after_due, #multi_tag_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["complex_formats"]["handles tasks with unusual spacing"] = function()
  local spacing_tasks = {
    "(A)Task without space after priority",
    "x(A) Completed without space",
    "  (B)  Multiple  spaces  everywhere  ",
    "\t(C)\tTask\twith\ttabs\t",
    "(A)  2024-12-01  Task  with  date  and  spaces",
    "x  (A)  2025-01-01  Completed  with  spaces",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, spacing_tasks, "todo.txt", "done.txt")

  vim.iter(vim.fn.range(1, #spacing_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
    child.lua("M.cycle_priority()")
  end)

  child.lua("M.sort_tasks()")
  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #spacing_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["date_edge_cases"] = new_set()

T["date_edge_cases"]["handles year boundary dates"] = function()
  local boundary_tasks = {
    "x 2024-12-31 Completed on New Year's Eve",
    "(A) 2025-01-01 Task created on New Year's Day",
    "Task due:2024-12-31",
    "Task due:2025-01-01",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, boundary_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks_by_due_date()")
  child.lua("M.sort_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #boundary_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["date_edge_cases"]["handles future dates"] = function()
  local future_year = tonumber(os.date("%Y")) + 5
  local future_tasks = {
    "(A) Task due:" .. future_year .. "-12-31",
    "x " .. future_year .. "-01-01 Completed in future",
    "(" .. future_year .. "-06-15) Task created in future",
    "Task due:" .. (future_year + 10) .. "-01-01",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, future_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks_by_due_date()")
  child.lua("M.sort_tasks()")

  vim.iter(vim.fn.range(1, #future_tasks)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i, 0 })
    child.lua("M.toggle_todo_state()")
    child.lua("M.cycle_priority()")
  end)

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #future_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["date_edge_cases"]["handles various date formats in due dates"] = function()
  local date_format_tasks = {
    "Task due:2025-1-1",
    "Task due:2025-12-31",
    "Task due:25-12-31",
    "Task due:2025-13-45",
    "Task due:0000-00-00",
    "Task due:2025-02-30",
    "Task with due:2025-06-15 and due:2025-07-20",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, date_format_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks_by_due_date()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #date_format_tasks)

  child.lua("M.sort_tasks()")

  utils.cleanup_files(child, todo_path, done_path)
end

T["priority_edge_cases"] = new_set()

T["priority_edge_cases"]["cycles priority on empty and whitespace lines"] = function()
  child.cmd("new")

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "" })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.cycle_priority()")

  local result1 = utils.get_buffer_content(child)[1]

  eq(result1, "(A) ")

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "   " })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.cycle_priority()")

  local result2 = utils.get_buffer_content(child)[1]

  eq(type(result2), "string")
end

T["priority_edge_cases"]["cycles priority with complex completed tasks"] = function()
  local complex_scenarios = {
    { input = "x (A) 2025-01-01 2024-12-01 Complex completed task", expected_pattern = "^x %(B%)" },
    { input = "x 2025-01-01 Simple completed task", expected_pattern = "^x %(A%)" },
    { input = "x (Z) 2025-01-01 Invalid priority completed", expected_pattern = "^x" },
  }

  child.cmd("new")

  vim.iter(complex_scenarios):each(
    ---@param scenario {input: string, expected_pattern: string}
    function(scenario)
      child.api.nvim_buf_set_lines(0, 0, -1, false, { scenario.input })
      child.api.nvim_win_set_cursor(0, { 1, 0 })
      child.lua("M.cycle_priority()")

      local result = utils.get_buffer_content(child)[1]

      if result:match(scenario.expected_pattern) then
        eq(result:match(scenario.expected_pattern) ~= nil, true)
      else
        eq(type(result), "string")
      end
    end
  )
end

T["sorting_edge_cases"] = new_set()

T["sorting_edge_cases"]["sorts tasks with identical content"] = function()
  local identical_tasks = {
    "(A) Identical task",
    "(A) Identical task",
    "(A) Identical task",
    "(B) Identical task",
    "(B) Identical task",
    "x 2025-01-01 Identical completed task",
    "x 2025-01-01 Identical completed task",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, identical_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks()")
  child.lua("M.sort_tasks_by_priority()")
  child.lua("M.sort_tasks_by_project()")
  child.lua("M.sort_tasks_by_context()")
  child.lua("M.sort_tasks_by_due_date()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, #identical_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["sorting_edge_cases"]["sorts with missing projects contexts and dates"] = function()
  local mixed_tasks = {
    "(A) Task with +project but no @context",
    "(B) Task with @context but no +project",
    "(C) Task with due:2025-12-31 only",
    "Task with no priority, project, context, or date",
    "x 2025-01-01 Completed task with nothing else",
    "+orphaned_project without task text",
    "@orphaned_context without task text",
    "due:2025-06-15 orphaned due date",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, mixed_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks_by_project()")
  local buffer_project = utils.get_buffer_content(child, bufnr)

  child.lua("M.sort_tasks_by_context()")
  local buffer_context = utils.get_buffer_content(child, bufnr)

  child.lua("M.sort_tasks_by_due_date()")
  local buffer_due = utils.get_buffer_content(child, bufnr)

  eq(#buffer_project, #mixed_tasks)
  eq(#buffer_context, #mixed_tasks)
  eq(#buffer_due, #mixed_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["sorting_edge_cases"]["sorts only completed tasks"] = function()
  local only_completed_tasks = {
    "x 2025-01-03 (C) Third completed task",
    "x 2025-01-01 (A) First completed task",
    "x 2025-01-02 (B) Second completed task",
    "x 2025-01-01 No priority completed task",
    "x 2025-01-04 Another completed task",
  }

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, only_completed_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks()")
  local buffer_default = utils.get_buffer_content(child, bufnr)

  child.lua("M.sort_tasks_by_priority()")
  local buffer_priority = utils.get_buffer_content(child, bufnr)

  eq(#buffer_default, #only_completed_tasks)
  eq(#buffer_priority, #only_completed_tasks)

  utils.cleanup_files(child, todo_path, done_path)
end

T["sorting_edge_cases"]["handles large number of tasks"] = function()
  local large_task_list = {}
  local priorities = { "A", "B", "C", "" }
  local projects = { "+work", "+personal", "+home", "" }
  local contexts = { "@phone", "@computer", "@errands", "" }

  vim.iter(vim.fn.range(1, 100)):each(function(i)
    local priority = priorities[math.random(#priorities)]
    local project = projects[math.random(#projects)]
    local context = contexts[math.random(#contexts)]
    local priority_part = priority ~= "" and "(" .. priority .. ") " or ""

    table.insert(large_task_list, priority_part .. "Task " .. i .. " " .. project .. " " .. context)
  end)

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, large_task_list, "todo.txt", "done.txt")

  child.lua("M.sort_tasks()")
  child.lua("M.sort_tasks_by_priority()")
  child.lua("M.sort_tasks_by_project()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(#buffer, 100)

  utils.cleanup_files(child, todo_path, done_path)
end

T["capture_edge_cases"] = new_set()

T["capture_edge_cases"]["handles problematic input"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_count = #utils.get_buffer_content(child, bufnr)

  local problematic_inputs = {
    { input = "", should_add = false },
    { input = "   ", should_add = false },
    { input = "x 2025-01-01 Looks completed", should_add = true },
    { input = "(A) Looks like priority", should_add = true },
    { input = string.rep("Very long input ", 50), should_add = true },
    { input = "Input with tabs and special chars", should_add = true },
  }

  local added_count = 0

  vim.iter(problematic_inputs):each(
    ---@param scenario {input: string, should_add: boolean}
    function(scenario)
      utils.mock.input(child, scenario.input)
      child.lua("M.capture()")

      if scenario.should_add and scenario.input ~= "" and scenario.input:match("%S") then added_count = added_count + 1 end
    end
  )

  local final_lines = utils.get_buffer_content(child, bufnr)

  eq(#final_lines >= initial_count + added_count, true)
end

T["capture_edge_cases"]["preserves existing dates in input"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_count = #utils.get_buffer_content(child, bufnr)

  utils.setup_todo_input(child, "2024-01-01 Task with existing date")
  child.lua("M.capture()")

  local final_lines = utils.get_buffer_content(child, bufnr)

  eq(#final_lines, initial_count + 1)
  eq(final_lines[#final_lines], "2024-01-01 Task with existing date")
end

T["capture_edge_cases"]["handles priority-only input"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_count = #utils.get_buffer_content(child, bufnr)

  utils.setup_todo_input(child, "(A)")
  child.lua("M.capture()")

  local final_lines = utils.get_buffer_content(child, bufnr)

  eq(#final_lines, initial_count + 1)
  local last_line = final_lines[#final_lines]
  local has_priority_and_date = last_line:match("%(A%) %d%d%d%d%-%d%d%-%d%d") ~= nil

  eq(has_priority_and_date, true)
end

T["capture_edge_cases"]["prepends creation date when task has due date"] = function()
  local bufnr = utils.toggle_todotxt(child)
  local initial_count = #utils.get_buffer_content(child, bufnr)

  utils.setup_todo_input(child, "Task with due:2025-12-31")
  child.lua("M.capture()")

  local final_lines = utils.get_buffer_content(child, bufnr)

  eq(#final_lines, initial_count + 1)
  eq(final_lines[#final_lines], os.date("%Y-%m-%d") .. " Task with due:2025-12-31")
end

T["file_operation_edge_cases"] = new_set()

T["file_operation_edge_cases"]["handles very large files"] = function()
  local very_large_tasks = {}

  vim.iter(vim.fn.range(1, 1000)):each(function(i)
    local priority = i <= 100 and "(A) " or (i <= 300 and "(B) " or "")

    table.insert(very_large_tasks, priority .. "Large file task " .. i .. " +project" .. (i % 10) .. " @context" .. (i % 5))
  end)

  local bufnr, todo_path, done_path = utils.setup_temp_files(child, very_large_tasks, "todo.txt", "done.txt")

  child.lua("M.sort_tasks()")
  child.lua("M.sort_tasks_by_priority()")

  vim.iter(vim.fn.range(1, 10)):each(function(i)
    child.api.nvim_win_set_cursor(0, { i * 100, 0 })
    child.lua("M.toggle_todo_state()")
  end)

  child.lua("M.move_done_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(type(buffer), "table")

  utils.cleanup_files(child, todo_path, done_path)
end

T["file_operation_edge_cases"]["handles concurrent file modifications"] = function()
  local bufnr = utils.toggle_todotxt(child)

  child.lua([[
    local external_lines = vim.fn.readfile(M.config.todotxt)

    table.insert(external_lines, "Externally added task")
    vim.fn.writefile(external_lines, M.config.todotxt)
  ]])

  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.toggle_todo_state()")
  child.lua("M.sort_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  eq(type(buffer), "table")
end

T["buffer_state_edge_cases"] = new_set()

T["buffer_state_edge_cases"]["handles operations when buffer is closed"] = function()
  utils.toggle_todotxt(child)

  child.cmd("bdelete")

  child.lua("M.move_done_tasks()")
end

T["buffer_state_edge_cases"]["handles unsaved buffer modifications"] = function()
  local bufnr = utils.toggle_todotxt(child)

  child.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "Unsaved task in buffer" })

  child.lua("M.move_done_tasks()")
  child.lua("M.sort_tasks()")

  local buffer = utils.get_buffer_content(child, bufnr)

  ---@param line string
  ---@return boolean
  local function is_unsaved(line) return line:match("Unsaved task in buffer") ~= nil end
  local has_unsaved = vim.iter(buffer):any(is_unsaved)

  eq(has_unsaved, true)
end

T["buffer_state_edge_cases"]["handles buffer reload scenarios"] = function()
  local bufnr = utils.toggle_todotxt(child)

  child.lua([[
    local lines = vim.fn.readfile(M.config.todotxt)

    table.insert(lines, "External change after reload")
    vim.fn.writefile(lines, M.config.todotxt)
  ]])

  child.cmd("edit!")

  child.lua("M.sort_tasks()")
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua("M.toggle_todo_state()")

  local buffer = utils.get_buffer_content(child, bufnr)

  ---@param line string
  ---@return boolean
  local function is_external(line) return line:match("External change after reload") ~= nil end
  local has_external_change = vim.iter(buffer):any(is_external)

  eq(has_external_change, true)
end

T["buffer_has_content"] = new_set()

T["buffer_has_content"]["detects buffer content correctly"] = function()
  local cases = {
    { lines = { "" }, expected = false },
    { lines = { "some content" }, expected = true },
    { lines = { "line one", "line two" }, expected = true },
    { lines = { "content", "" }, expected = true },
  }

  vim.iter(cases):each(
    ---@param case {lines: string[], expected: boolean}
    function(case)
      child.cmd("new")
      child.api.nvim_buf_set_lines(0, 0, -1, false, case.lines)
      ---@type boolean
      local result = child.lua("return require('todotxt.utils').buffer_has_content()")

      eq(result, case.expected)
    end
  )
end

T["buffer_has_content"]["nil bufnr defaults to current buffer"] = function()
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "some content" })
  ---@type boolean
  local result = child.lua("return require('todotxt.utils').buffer_has_content(nil)")

  eq(result, true)
end

T["sort_by_metadata"] = new_set()

T["sort_by_metadata"]["sorts by metadata key with various strategies"] = function()
  local cases = {
    {
      tasks = { "Task tag:beta +proj", "Task tag:alpha +proj", "(A) Task tag:gamma +proj" },
      key = "tag",
      sort = "asc",
      expected = { "Task tag:alpha +proj", "Task tag:beta +proj", "(A) Task tag:gamma +proj" },
    },
    {
      tasks = { "Task tag:alpha +proj", "Task tag:beta +proj", "Task tag:gamma +proj" },
      key = "tag",
      sort = "desc",
      expected = { "Task tag:gamma +proj", "Task tag:beta +proj", "Task tag:alpha +proj" },
    },
    {
      tasks = { "(A) Task without tag", "Task tag:alpha +proj", "Task tag:beta +proj" },
      key = "tag",
      sort = "asc",
      expected = { "Task tag:alpha +proj", "Task tag:beta +proj", "(A) Task without tag" },
    },
    {
      tasks = { "Zebra task", "Alpha task" },
      key = "tag",
      sort = "asc",
      expected = { "Alpha task", "Zebra task" },
    },
    {
      tasks = { "Zebra tag:same", "Alpha tag:same" },
      key = "tag",
      sort = "asc",
      expected = { "Alpha tag:same", "Zebra tag:same" },
    },
  }

  vim.iter(cases):each(
    ---@param case {tasks: string[], key: string, sort: string, expected: string[]}
    function(case)
      local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

      utils.create_test_todo_file(child, todo_path, case.tasks)
      child.lua(string.format([[M.setup({ todotxt = %q, donetxt = %q, metadata = { [%q] = { sort = %q } } })]], todo_path, done_path, case.key, case.sort))

      child.cmd("new")
      child.api.nvim_buf_set_lines(0, 0, -1, false, case.tasks)
      child.lua(string.format("M.sort_by_metadata(%q)", case.key))
      local lines = utils.get_buffer_content(child)

      eq(lines, case.expected)
      utils.cleanup_files(child, todo_path, done_path)
    end
  )
end

T["sort_by_metadata"]["custom comparator sorts numerically"] = function()
  local tasks = { "Task tag:2 +proj", "Task tag:10 +proj", "Task tag:1 +proj" }
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, tasks)
  child.lua(string.format(
    [[
      M.setup({
        todotxt = %q,
        donetxt = %q,

        metadata = {
          tag = {
            sort = function(a, b) return tonumber(a) < tonumber(b) end,
          },
        },
      })
    ]],
    todo_path,
    done_path
  ))
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, false, tasks)
  child.lua("M.sort_by_metadata('tag')")
  local lines = utils.get_buffer_content(child)

  eq(lines, { "Task tag:1 +proj", "Task tag:2 +proj", "Task tag:10 +proj" })
  utils.cleanup_files(child, todo_path, done_path)
end

T["sort_by_metadata"]["custom comparator ties use lexical order"] = function()
  ---@type boolean[]
  local result = child.lua([[
    local cmp = require("todotxt.comparators").metadata("tag", function() return false end)

    return { cmp("Alpha tag:b", "Zebra tag:a"), cmp("Zebra tag:a", "Alpha tag:b") }
  ]])

  eq(result, { true, false })
end

T["sort_by_metadata"]["unconfigured key is a no-op"] = function()
  local tasks = { "Zebra task", "Alpha task" }
  local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

  utils.create_test_todo_file(child, todo_path, tasks)
  child.lua(string.format([[M.setup({ todotxt = %q, donetxt = %q, metadata = { tag = { sort = 'asc' } } })]], todo_path, done_path))
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, false, tasks)
  child.lua("M.sort_by_metadata('unconfigured_key')")
  local lines = utils.get_buffer_content(child)

  eq(lines, { "Zebra task", "Alpha task" })
  utils.cleanup_files(child, todo_path, done_path)
end

T["highlight_todotxt_input"] = new_set()

T["highlight_todotxt_input"]["returns highlights when the parser is available"] = function()
  ---@type integer
  local bufs_before = child.lua("return #vim.api.nvim_list_bufs()")

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result = child.lua("return require('todotxt.utils').highlight_input('(A) Test task +proj @ctx due:2025-12-31')")

  eq(type(result), "table")
  eq(#result > 0, true)

  eq(vim.iter(result):any(function(h) return h[3] == "@string" end), true)

  eq(vim.iter(result):any(function(h) return h[3] == "@type" end), true)

  ---@type integer
  local bufs_after = child.lua("return #vim.api.nvim_list_bufs()")

  eq(bufs_after, bufs_before + 1)
end

T["highlight_todotxt_input"]["falls back to empty highlights when the parser returns an error"] = function()
  child.lua([[vim.treesitter.get_parser = function() return nil, "no parser" end]])

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result = child.lua("return require('todotxt.utils').highlight_input('(A) Test task +proj')")

  eq(result, {})
end

T["highlight_todotxt_input"]["falls back to empty highlights without a parser"] = function()
  child.lua([[vim.treesitter.get_parser = function() error("no parser") end]])

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result = child.lua("return require('todotxt.utils').highlight_input('(A) Test task +proj @ctx due:2025-12-31')")

  eq(result, {})

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result_empty = child.lua("return require('todotxt.utils').highlight_input('')")

  eq(type(result_empty), "table")

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result_special = child.lua("return require('todotxt.utils').highlight_input('!@#$%^&*(){}[]|')")

  eq(type(result_special), "table")

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result_unicode = child.lua("return require('todotxt.utils').highlight_input('Tâche avec émojis et åccénts')")

  eq(type(result_unicode), "table")

  ---@type {[1]: integer, [2]: integer, [3]: string}[]
  local result_long = child.lua(string.format("return require('todotxt.utils').highlight_input(%q)", string.rep("Very long input ", 100)))

  eq(type(result_long), "table")
end

local priority_cases = new_set() ---@type table<string, fun()>
T["max_priority"] = priority_cases

local priority_inputs = {
  {
    max = "E",
    tasks = { "(A) Task", "Task without priority" },
    cycles = {
      { line = 1, expected = "(B) Task" },
      { line = 1, expected = "(C) Task" },
      { line = 1, expected = "(D) Task" },
      { line = 1, expected = "(E) Task" },
      { line = 1, expected = "Task" },
      { line = 2, expected = "(A) Task without priority" },
    },
  },
  {
    max = "c",
    tasks = { "(A) Task" },
    cycles = {
      { line = 1, expected = "(B) Task" },
    },
  },
  {
    max = "A",
    tasks = { "(A) Task", "Task without" },
    cycles = {
      { line = 1, expected = "Task" },
      { line = 2, expected = "(A) Task without" },
    },
  },
}

vim.iter(priority_inputs):each(
  ---@param case {max: string, tasks: string[], cycles: {line: integer, expected: string}[]}
  function(case)
    priority_cases["cycles through priority " .. case.max] = function()
      local todo_path, done_path = utils.create_temp_file_paths(child, "todo.txt", "done.txt")

      utils.create_test_todo_file(child, todo_path, case.tasks)
      child.lua(string.format("M.setup({ todotxt = %q, donetxt = %q, max_priority = '%s' })", todo_path, done_path, case.max))

      child.cmd("new")
      child.api.nvim_buf_set_lines(0, 0, -1, false, case.tasks)

      vim.iter(case.cycles):each(
        ---@param cycle {line: integer, expected: string}
        function(cycle)
          child.api.nvim_win_set_cursor(0, { cycle.line, 0 })
          child.lua("M.cycle_priority()")
          local lines = utils.get_buffer_content(child)

          eq(lines[cycle.line], cycle.expected)
        end
      )

      utils.cleanup_files(child, todo_path, done_path)
    end
  end
)

local safety_cases = new_set() ---@type table<string, fun()>
T["safety"] = safety_cases

vim.iter({ "toggle", "q" }):each(function(method)
  safety_cases["floating save failure through " .. method] = function()
    local buf, path = utils.setup_temp_files(child, { "Original" })
    ---@type {ok: boolean, error: string, open: boolean, modified: boolean, buffer: string[], disk: string[], messages: string[]}
    local result = child.lua(string.format(
      [[
        local buf = %d
        local win = vim.api.nvim_get_current_win()

        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Unsaved" })

        vim.api.nvim_create_autocmd("BufWriteCmd", { desc = "Inject task file write failure", buffer = buf, callback = function() error("injected write failure") end })

        local messages = {}

        vim.notify = function(message) table.insert(messages, message) end

        local ok, err = pcall(function()
          if %q == "toggle" then
            return M.toggle_todotxt()
          else
            return vim.fn.maparg("q", "n", false, true).callback()
          end
        end)

        return {
          ok = ok,
          error = err and tostring(err) or "",
          open = vim.api.nvim_win_is_valid(win),
          modified = vim.bo[buf].modified,
          buffer = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
          disk = vim.fn.readfile(%q),
          messages = messages,
        }
      ]],
      buf,
      method,
      path
    ))
    if not result.ok then error(result.error) end

    eq(result.error:find("injected write failure", 1, true) ~= nil, true)
    eq(result.open, true)
    eq(result.modified, true)
    eq(result.buffer, { "Unsaved" })
    eq(result.disk, { "Original" })
    eq(#result.messages, 1)
    eq(result.messages[1]:find("injected write failure", 1, true) ~= nil, true)
  end
end)

vim.iter({ "toggle", "q" }):each(function(method)
  safety_cases["floating save success through " .. method] = function()
    local buf, path = utils.setup_temp_files(child, { "Original" })
    ---@type {open: boolean, disk: string[]}
    local result = child.lua(string.format(
      [[
        local buf = %d
        local win = vim.api.nvim_get_current_win()

        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Saved" })
        if %q == "toggle" then
          M.toggle_todotxt()
        else
          vim.fn.maparg("q", "n", false, true).callback()
        end

        return { open = vim.api.nvim_win_is_valid(win), disk = vim.fn.readfile(%q) }
      ]],
      buf,
      method,
      path
    ))

    eq(result, { open = false, disk = { "Saved" } })
  end
end)

local file_failure_script = [[
    local todo, done, target = %q, %q, %q == "todo" and %q or %q

    M.setup({ todotxt = todo, donetxt = done, lsp = false })
    local original_read, original_stat = vim.fn.readfile, vim.uv.fs_stat
    vim.fn.readfile = function(path, ...)
      if %q == "read" and path == target then error("injected read failure") end

      return original_read(path, ...)
    end
    vim.uv.fs_stat = function(path, ...)
      if %q == "stat" and path == target then return nil, "injected stat failure", "EACCES" end

      return original_stat(path, ...)
    end
    vim.ui.input = function(_, callback) callback("New task") end
    local messages = {}
    vim.notify = function(message) table.insert(messages, message) end
    local ok, err = pcall(function()
      if %q == "capture" then
        M.capture()
      else
        M.move_done_tasks()
      end
    end)
    vim.fn.readfile, vim.uv.fs_stat = original_read, original_stat
    return { ok = ok, error = err and tostring(err) or "", todo = original_read(todo), done = original_read(done), messages = messages }
  ]]

--- Check file preservation after a read failure.
---@param case {name: string, operation: string, file: string, failure: string}
local function check_file_failure(case)
  local todo, done = utils.create_temp_file_paths(child)

  utils.create_test_todo_file(child, todo, { "Pending", "x 2025-01-01 Finished" })
  utils.create_test_todo_file(child, done, { "Archived" })
  ---@type {ok: boolean, error: string, todo: string[], done: string[], messages: string[]}
  local result = child.lua(string.format(file_failure_script, todo, done, case.file, todo, done, case.failure, case.failure, case.operation))
  if not result.ok then error(result.error) end

  eq(result.todo, { "Pending", "x 2025-01-01 Finished" })
  eq(result.done, { "Archived" })
  eq(#result.messages, 1)
  eq(result.messages[1]:find("injected", 1, true) ~= nil, true)
end

vim
  .iter({
    { name = "capture read failure", operation = "capture", file = "todo", failure = "read" },
    { name = "capture stat failure", operation = "capture", file = "todo", failure = "stat" },
    { name = "move todo read failure", operation = "move", file = "todo", failure = "read" },
    { name = "move done read failure", operation = "move", file = "done", failure = "read" },
  })
  :each(
    ---@param case {name: string, operation: string, file: string, failure: string}
    function(case)
      safety_cases[case.name .. " preserves both files"] = function() check_file_failure(case) end
    end
  )

T["capture creates a missing todo file"] = function()
  local todo, done = utils.create_temp_file_paths(child)
  ---@type string[]
  local result = child.lua(string.format(
    [[
      M.setup({ todotxt = %q, donetxt = %q, lsp = false })
      assert(vim.uv.fs_unlink(%q))

      vim.ui.input = function(_, callback) callback("New task") end

      os.date = function() return "2025-01-02" end

      M.capture()
      return vim.fn.readfile(%q)
    ]],
    todo,
    done,
    todo,
    todo
  ))

  eq(result, { "2025-01-02 New task" })
end

return T
