--- *todotxt.nvim*
---
--- todotxt.nvim manages todo.txt and done.txt files. It provides task actions,
--- sorting, optional priority hints, and an in-process LSP server.
---
--- Setup ~
--- *todotxt-setup*
---
--- Register the filetype for the files you use, then call setup:
--- >lua
---   vim.filetype.add({
---     filename = { ['todo.txt'] = 'todotxt', ['done.txt'] = 'todotxt' },
---   })
---   local err = require('todotxt').setup({
---     ghost_text = { enable = false },
---   })
---   if err then return end
--- <
--- Setup returns an error on failure.
--- All options are optional:
--- - `todotxt`: todo file. The default is `~/Documents/todo.txt`.
--- - `donetxt`: completed task file. The default is `~/Documents/done.txt`.
--- - `max_priority`: one letter from `A` to `Z`, without case sensitivity.
---   The default is `C`.
--- - `parser`: `regex` or `ts`. The default is `regex`.
--- - `lsp`: start the in-process server for `todotxt` buffers. Default: true.
--- - `metadata`: map keys to `{ sort = 'asc' }`, `{ sort = 'desc' }`,
---   or a comparator function. The default is an empty table.
--- - `ghost_text`: configure priority hints. See |todotxt-ghost-text|.
---
--- Requirements ~
--- *todotxt-requirements*
---
--- Use Neovim 0.13 or newer. The default regex parser needs no
--- Tree-sitter parser. Install the `todotxt` parser for `parser = 'ts'`,
--- Tree-sitter highlighting, and task capture input highlights.
---
--- Commands ~
--- *todotxt-commands*
---
--- - `:TodoTxt` opens or closes the todo file in a floating window.
--- - `:TodoTxt new` prompts for a task. It adds today's date when needed.
--- - `:TodoTxt ghost` toggles priority hints.
--- - `:DoneTxt` opens or closes the completed task file.
---
--- The plugin sets no global keymaps. The commands also have Lua functions:
--- |todotxt.toggle_todotxt()|, |todotxt.toggle_donetxt()|, and
--- |todotxt.capture()|. Use |todotxt.move_done_tasks()| to move completed
--- tasks to the done file. Floating windows check for external file changes
--- before writing and do not force writes to read-only files. Archiving checks
--- both loaded files for external changes before writing. Opening a float
--- replaces the buffer-local `q` mapping. It saves and closes the current
--- window. The mapping also applies in other windows that show that buffer.
---
--- Priority and metadata ~
--- *todotxt-tasks*
---
--- |todotxt.toggle_todo_state()| marks or unmarks the current task.
--- |todotxt.cycle_priority()| cycles from `A` through `max_priority` and
--- then removes the priority. Sorting functions operate on the current buffer.
--- Completed tasks follow incomplete tasks.
---
--- Configure metadata to add sort actions for your keys:
--- >lua
---   require('todotxt').setup({
---     metadata = {
---       due = { sort = 'asc' },
---       effort = { sort = function(a, b) return tonumber(a) < tonumber(b) end },
---     },
---   })
--- <
--- A comparator receives two metadata values and returns true when the first
--- value sorts before the second.
---
--- Ghost text ~
--- *todotxt-ghost-text*
---
--- Pass `ghost_text` to setup before using `:TodoTxt ghost`. Hints are off
--- by default. Enable them on setup or toggle them later:
--- >lua
---   require('todotxt').setup({
---     ghost_text = {
---       enable = true,
---       mappings = { ['(A)'] = 'today', ['(B)'] = 'tomorrow' },
---       prefix = ' ',
---       highlight = 'Comment',
---     },
---   })
--- <
--- Default hints are `today` for `(A)`, `tomorrow` for `(B)`, and
--- `this week` for `(C)`. The default prefix is a space and the default
--- highlight is `Comment`.
---
--- LSP ~
--- *todotxt-lsp*
---
--- The in-process server starts for the `todotxt` filetype unless setup uses
--- `lsp = false`. It provides completion, formatting, code actions, references,
--- and rename. Completion uses `(` for priorities, `+` for projects, and
--- `@` for contexts. Manual completion also includes metadata keys.
---
--- Formatting places the completion marker, priority, dates, description,
--- metadata, contexts, and projects in that order. It retains duplicate
--- metadata entries. Tags use whitespace boundaries. Formatting preserves
--- embedded punctuation, email addresses, and URLs. References and rename
--- operate on a project or context tag in the requested buffer.
---
--- Development ~
--- *todotxt-development*
---
--- Run `devenv test` for the checks and tests. LuaLS checks ordinary Lua
--- files, including tests. It does not check Lua inside child-process strings.
---
--- Troubleshooting ~
--- *todotxt-health*
---
--- Run `:checkhealth todotxt` to check the configured files and parser.
--- The Tree-sitter grammar is required only when `parser = 'ts'`. Input
--- highlighting also uses the grammar when it is available.
---
--- Apache License 2.0 Copyright (c) 2024 Pedro Mendes
---
---@tag todotxt
---@tag :TodoTxt
---@tag :DoneTxt

local todotxt = {}

---@private
local config = {}

local Priority = require("todotxt.priority")
local comparators = require("todotxt.comparators")
local lsp = require("todotxt.lsp")
local parser = require("todotxt.parser")
local sorter = require("todotxt.sorter")
local task = require("todotxt.task")
local utils = require("todotxt.utils")

--- Open or close the todo file in a floating window.
---@return string|nil error Window, write, or hint error, or nil on success.
todotxt.toggle_todotxt = function() return utils.floating.toggle(config.todotxt, "todotxt") end

--- Open or close the done file in a floating window.
---@return string|nil error Window, write, or hint error, or nil on success.
todotxt.toggle_donetxt = function() return utils.floating.toggle(config.donetxt, "donetxt", "done.txt") end

--- Mark a task complete or return it to the todo state.
--- A completed task receives today's completion date.
---@param row integer|nil 0-indexed line, defaults to the cursor line
---@return string|nil error Parse or buffer error, or nil on success.
todotxt.toggle_todo_state = function(row)
  local buf, start_row, line = utils.get_infos(row)
  local completed, err = task.is_completed(line)
  if err ~= nil or completed == nil then return err or "Could not parse task" end

  local target = completed and task.State.TODO or task.State.DONE
  local formatted
  formatted, err = task.format(line, target)
  if err ~= nil or formatted == nil then return err or "Could not format task" end

  local ok
  ok, err = pcall(utils.set_line, buf, start_row, formatted)
  if not ok then return tostring(err) end
end

--- Sort tasks by completion status, priority, creation date, and text.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_tasks = function() return sorter.sort(comparators.default) end

--- Sort tasks in the current buffer by priority.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_tasks_by_priority = function() return sorter.sort(comparators.priority) end

--- Sort tasks in the current buffer by project.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_tasks_by_project = function() return sorter.sort(comparators.project) end

--- Sort tasks in the current buffer by context.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_tasks_by_context = function() return sorter.sort(comparators.context) end

--- Sort tasks in the current buffer by due date.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_tasks_by_due_date = function() return sorter.sort(comparators.due_date) end

--- Sort tasks in the current buffer by a configured metadata key.
---@param key string Configured metadata key.
---@return string|nil error Sort error, or nil on success.
todotxt.sort_by_metadata = function(key)
  local meta = config.metadata[key]
  if not meta then return end

  return sorter.sort(comparators.metadata(key, meta.sort))
end

--- Cycle a task through the configured priorities and no priority.
---@param row integer|nil 0-indexed line, defaults to the cursor line
---@return string|nil error Parse or buffer error, or nil on success.
todotxt.cycle_priority = function(row)
  local buf, start_row, line = utils.get_infos(row)

  if line == "" then
    local ok, err = pcall(utils.set_line, buf, start_row, "(" .. config.ring.first .. ") ")
    if not ok then return tostring(err) end

    return
  end

  local parsed, err = parser.parse(line)
  if err ~= nil or parsed == nil then return err or "Could not parse task" end

  if parsed.priority then
    parsed.priority = config.ring:next(parsed.priority)
  else
    parsed.priority = config.ring.first
  end

  local ok
  ok, err = pcall(utils.set_line, buf, start_row, parser.build(parsed))
  if not ok then return tostring(err) end
end

--- Reject paths that identify the same task file.
---@param todo string Todo file path.
---@param done string Done file path.
---@return string|nil error
---@private
local function check_distinct_files(todo, done)
  if utils.abs_path(todo) == utils.abs_path(done) then return "Todo and done paths refer to the same file" end

  local first, first_err, first_code = vim.uv.fs_stat(todo)
  if not first and first_err and first_code ~= "ENOENT" then return tostring(first_err) end

  local second, second_err, second_code = vim.uv.fs_stat(done)
  if not second and second_err and second_code ~= "ENOENT" then return tostring(second_err) end

  if first and second and first.ino ~= 0 and second.ino ~= 0 and first.dev == second.dev and first.ino == second.ino then return "Todo and done paths refer to the same file" end
end

--- Process a captured task.
---@private
---@param input string|nil
local function capture_input(input)
  if not input or input == "" then
    vim.notify("No input provided.", vim.log.levels.ERROR, { title = "todo.txt" })
    return
  end

  local new_todo, err = utils.format_new_todo(input)
  if err ~= nil or new_todo == nil then
    vim.notify("Failed to parse task: " .. tostring(err or "Could not format task"), vim.log.levels.ERROR, { title = "todo.txt" })
    return
  end

  local source
  source, err = utils.get_todo_source(config)
  if err ~= nil or source == nil then
    vim.notify("Failed to read " .. config.todotxt .. ": " .. tostring(err or "Could not read todo source"), vim.log.levels.ERROR, { title = "todo.txt" })
    return
  end

  local lines, buf = source.lines, source.buf

  table.insert(lines, new_todo)

  if buf and vim.api.nvim_buf_is_valid(buf) then
    local changed
    changed, err = pcall(utils.set_lines, buf, lines)
    if not changed then
      vim.notify("Failed to update " .. config.todotxt .. ": " .. tostring(err), vim.log.levels.ERROR, { title = "todo.txt" })
      return
    end

    err = utils.update_buffer_if_open(config.todotxt, lines, buf)
    if err ~= nil then vim.notify("Failed to update " .. config.todotxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" }) end
    return
  end

  err = utils.write_file_atomic(config.todotxt, lines, source.format)

  if err ~= nil then
    vim.notify("Failed to write " .. config.todotxt .. ": " .. tostring(err), vim.log.levels.ERROR, { title = "todo.txt" })
    return
  end

  err = utils.update_buffer_if_open(config.todotxt, lines, nil, true)
  if err ~= nil then vim.notify("Failed to update " .. config.todotxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" }) end
end

--- Prompt for a task and add its creation date when needed.
todotxt.capture = function() vim.ui.input({ prompt = "New Todo: ", highlight = utils.highlight_input }, capture_input) end

--- Check loaded archive buffers for external changes.
---@private
---@return string|nil error
local function check_archive_conflicts()
  local failure = nil ---@type string|nil
  ---@param path string
  ---@return boolean
  local function conflict(path)
    local target = utils.abs_path(path)

    ---@param buf integer
    ---@return boolean
    local function check(buf)
      if not vim.api.nvim_buf_is_loaded(buf) or utils.abs_path(vim.api.nvim_buf_get_name(buf)) ~= target then return false end

      failure = utils.check_file_conflict(buf, path)
      return failure ~= nil
    end
    return vim.iter(vim.api.nvim_list_bufs()):find(check) ~= nil
  end
  vim.iter({ config.todotxt, config.donetxt }):find(conflict)

  return failure
end

--- Write the completed task file and update its buffers.
---@private
---@param lines string[] Completed tasks.
---@param format TodoFileFormat Original file format.
---@return string|nil error
local function write_done_tasks(lines, format)
  local err = utils.write_file_atomic(config.donetxt, lines, format)
  if err ~= nil then
    vim.notify("Failed to write " .. config.donetxt .. ": " .. tostring(err), vim.log.levels.ERROR, { title = "todo.txt" })
    return tostring(err)
  end

  err = utils.update_buffer_if_open(config.donetxt, lines, nil, true)
  if err ~= nil then
    vim.notify("Failed to update " .. config.donetxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end
end

--- Write remaining tasks and preserve the buffer after a write failure.
---@private
---@param todo_buf integer|nil Loaded todo buffer.
---@param todo string[] Original tasks.
---@param remaining_todo_lines string[] Remaining tasks.
---@param format TodoFileFormat Original file format.
---@return string|nil error
local function write_remaining_tasks(todo_buf, todo, remaining_todo_lines, format)
  local err = nil ---@type string|nil
  if todo_buf and vim.api.nvim_buf_is_valid(todo_buf) then
    local ok
    ok, err = pcall(utils.set_lines, todo_buf, remaining_todo_lines)
    if not ok then
      vim.notify("Failed to update " .. config.todotxt .. ": " .. tostring(err) .. ". The done file may contain duplicates.", vim.log.levels.ERROR, { title = "todo.txt" })
      return tostring(err)
    end

    local fixendofline = vim.bo[todo_buf].fixendofline
    vim.bo[todo_buf].fixendofline = false
    ok, err = pcall(vim.api.nvim_buf_call, todo_buf, function() vim.cmd("write") end)
    if vim.api.nvim_buf_is_valid(todo_buf) then vim.bo[todo_buf].fixendofline = fixendofline end

    if not ok then
      local restored, restore_err = pcall(utils.set_lines, todo_buf, todo)
      if not restored then vim.lsp.log.warn("[todotxt] buffer restore failed: " .. tostring(restore_err)) end
      vim.notify("Failed to write " .. config.todotxt .. ": " .. tostring(err) .. ". The done file may contain duplicates.", vim.log.levels.ERROR, { title = "todo.txt" })
      return tostring(err)
    end

    err = utils.update_buffer_if_open(config.todotxt, remaining_todo_lines, todo_buf, true)
    if err ~= nil then
      vim.notify("Failed to update " .. config.todotxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
      return err
    end
  else
    err = utils.write_file_atomic(config.todotxt, remaining_todo_lines, format)

    if err ~= nil then
      vim.notify("Failed to write " .. config.todotxt .. ": " .. tostring(err), vim.log.levels.ERROR, { title = "todo.txt" })
      return tostring(err)
    end

    err = utils.update_buffer_if_open(config.todotxt, remaining_todo_lines, nil, true)
    if err ~= nil then
      vim.notify("Failed to update " .. config.todotxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
      return err
    end
  end
end

--- Move completed tasks from the todo file to the done file.
--- Write the done file first, so a failure never drops tasks.
---@return string|nil error Read, parse, or write error, or nil on success.
todotxt.move_done_tasks = function()
  local err = check_distinct_files(config.todotxt, config.donetxt)
  if err ~= nil then
    vim.notify(err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  local todo_source
  todo_source, err = utils.get_todo_source(config)
  if err ~= nil or todo_source == nil then
    err = err or "Could not read todo source"
    vim.notify("Failed to read " .. config.todotxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  local done_source
  done_source, err = utils.get_file_source(config.donetxt)
  if err ~= nil or done_source == nil then
    err = err or "Could not read done source"
    vim.notify("Failed to read " .. config.donetxt .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  err = check_archive_conflicts()
  if err ~= nil then
    vim.notify(err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  local todo, todo_buf, done = todo_source.lines, todo_source.buf, done_source.lines
  local remaining_todo_lines, moved_count, parse_err = task.partition(todo, done)
  if parse_err ~= nil then
    vim.notify("Failed to parse task: " .. tostring(parse_err), vim.log.levels.ERROR, { title = "todo.txt" })
    return parse_err
  end

  if moved_count == 0 then
    vim.notify("No completed tasks found to move.", vim.log.levels.WARN, { title = "todo.txt" })
    return
  end

  err = write_done_tasks(done, done_source.format)
  if err ~= nil then return err end

  err = write_remaining_tasks(todo_buf, todo, remaining_todo_lines, todo_source.format)
  if err ~= nil then return err end

  vim.notify(string.format("Moved %d completed task(s) to %s.", moved_count, vim.fs.basename(config.donetxt)), vim.log.levels.INFO, { title = "todo.txt" })
end

--- Toggle priority hints.
---@return string|nil error Parse error, or nil on success.
todotxt.toggle_ghost_text = function() return require("todotxt.ghost_text").toggle() end

--- Register the task commands.
---@private
local function register_commands()
  vim.api.nvim_create_user_command("TodoTxt", function(args)
    local cmd = args.fargs[1]

    if not cmd then
      require("todotxt").toggle_todotxt()
      return
    end

    if cmd == "new" then
      require("todotxt").capture()
      return
    end

    if cmd == "ghost" then
      local err = todotxt.toggle_ghost_text()
      if err ~= nil then vim.notify("Failed to update priority hints: " .. err, vim.log.levels.ERROR, { title = "todo.txt" }) end
      return
    end

    vim.notify("TodoTxt: Unknown command: " .. cmd .. ". Available: new, ghost", vim.log.levels.ERROR)
  end, {
    nargs = "?",
    desc = "TodoTxt commands (default: toggle, 'new': create entry, 'ghost': toggle ghost text)",

    --- @param arg string
    complete = function(arg)
      ---@param command string
      ---@return integer|nil
      local function matches(command) return command:find(arg, 1, true) end
      return vim.iter({ "new", "ghost" }):filter(matches):totable()
    end,
  })

  vim.api.nvim_create_user_command("DoneTxt", function() require("todotxt").toggle_donetxt() end, {
    nargs = 0,
    desc = "Toggle the done.txt file in a floating window",
  })
end

--- Configure todotxt.nvim. See |todotxt-setup| for options and defaults.
---@param opts? Setup Options that override the defaults.
---@return string|nil error Setup error, or nil on success.
todotxt.setup = function(opts)
  if vim.fn.has("nvim-0.13") == 0 then return "Neovim 0.13 or newer is required" end
  local ok, setup_err = pcall(function()
    opts = opts or {}
    local todo = vim.fn.fnamemodify(opts.todotxt or vim.fs.joinpath(vim.env.HOME, "Documents", "todo.txt"), ":p")
    local done = vim.fn.fnamemodify(opts.donetxt or vim.fs.joinpath(vim.env.HOME, "Documents", "done.txt"), ":p")
    local identity_err = check_distinct_files(todo, done)
    if identity_err ~= nil then error(identity_err, 0) end
    local ring = Priority.new(opts.max_priority)

    if vim.fn.mkdir(vim.fs.dirname(todo), "p") ~= 1 then error("could not create todo directory") end
    if vim.fn.mkdir(vim.fs.dirname(done), "p") ~= 1 then error("could not create done directory") end

    local fd, create_err, create_code = vim.uv.fs_open(todo, "wx", 420)
    if not fd and create_code ~= "EEXIST" then error("could not create " .. todo .. ": " .. tostring(create_err)) end

    if fd then
      local closed, close_err = vim.uv.fs_close(fd)
      if not closed then error("could not close " .. todo .. ": " .. tostring(close_err)) end
    end

    identity_err = check_distinct_files(todo, done)
    if identity_err ~= nil then error(identity_err, 0) end

    config.todotxt = todo
    config.donetxt = done
    config.metadata = opts.metadata or {}
    config.ring = ring
    config.parser = opts.parser or "regex"
    parser.use(config.parser)

    if opts.ghost_text then require("todotxt.ghost_text").setup(opts.ghost_text) end

    local lsp_group = vim.api.nvim_create_augroup("TodoTxtLsp", { clear = true })

    if opts.lsp ~= false then
      lsp.set_config({ ring = config.ring, metadata = config.metadata })

      vim.api.nvim_create_autocmd("FileType", {
        desc = "Start todo.txt language server",
        group = lsp_group,
        pattern = "todotxt",

        callback = function(args) lsp.start(args.buf) end,
      })
    end

    register_commands()
  end)

  if not ok then return tostring(setup_err) end
end

todotxt.config = config

return todotxt
