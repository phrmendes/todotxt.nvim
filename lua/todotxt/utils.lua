---
--- General-purpose utilities for the todotxt plugin.
---
--- ==============================================================================
--- @module "todotxt.utils"

local parser = require("todotxt.parser")

--- @type { todotxt: WindowParameters, donetxt: WindowParameters }
local state = { todotxt = { buf = -1, win = -1 }, donetxt = { buf = -1, win = -1 } }
local saved_files = {} ---@type table<integer, {sec: integer, nsec: integer}|false|"conflict">

---@alias TodoFileFormat {separator: string, bom: boolean, final: boolean}
---@alias TodoFileSource {lines: string[], buf: integer|nil, format: TodoFileFormat}

local utils = {}
utils.floating = {}

utils.DATE_FORMAT = "%Y-%m-%d"

--- Track file changes for a buffer.
---@param buf integer
---@param path string
local function track_file(buf, path)
  if saved_files[buf] == nil then
    local stat = vim.uv.fs_stat(path)
    saved_files[buf] = stat and stat.mtime or false
  end

  local group = vim.api.nvim_create_augroup("TodoTxtFile" .. buf, { clear = true })

  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, {
    desc = "Track task file modification time",
    group = group,
    buffer = buf,

    callback = function()
      local written = vim.uv.fs_stat(path)
      saved_files[buf] = written and written.mtime or false
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    desc = "Clear task file modification time",
    group = group,
    buffer = buf,
    once = true,

    callback = function() saved_files[buf] = nil end,
  })
end

--- Check whether a loaded buffer conflicts with its file.
---@param buf integer Buffer to check.
---@param path string File to check.
---@return string|nil error
function utils.check_file_conflict(buf, path)
  local previous = saved_files[buf]
  local stat, stat_err, code = vim.uv.fs_stat(path)
  if not stat and code ~= "ENOENT" then return tostring(stat_err or ("Could not inspect " .. path)) end

  if previous ~= nil then
    if previous == "conflict" then return "File changed outside Neovim: " .. path end
    if (not previous and stat) or (previous and (not stat or previous.sec ~= stat.mtime.sec or previous.nsec ~= stat.mtime.nsec)) then return "File changed outside Neovim: " .. path end

    return
  end

  local changed = false
  local group = vim.api.nvim_create_augroup("TodoTxtConflictCheck" .. buf, { clear = true })

  vim.api.nvim_create_autocmd("FileChangedShell", {
    desc = "Detect external task file changes",
    group = group,
    buffer = buf,

    callback = function()
      changed = true
      vim.v.fcs_choice = ""
    end,
  })

  local autoread = vim.bo[buf].autoread
  vim.bo[buf].autoread = false

  local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("checktime " .. buf) end)

  vim.bo[buf].autoread = autoread
  vim.api.nvim_del_augroup_by_id(group)
  if not ok then return tostring(err) end

  track_file(buf, path)
  if changed then
    saved_files[buf] = "conflict"
    return "File changed outside Neovim: " .. path
  end
end

--- Save a buffer and report write errors.
--- @param buf integer Buffer to save.
--- @param path string File path used in error messages.
--- @return string|nil error Write error, or nil on success.
---@private
local function save_buffer(buf, path)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  local err = utils.check_file_conflict(buf, path)
  if err ~= nil then
    vim.notify(err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  local stat = vim.uv.fs_stat(path)
  if stat and not vim.bo[buf].modified then return end

  local ok

  ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent write") end)

  if not ok then
    vim.notify("Failed to write " .. path .. ": " .. tostring(err), vim.log.levels.ERROR, { title = "todo.txt" })
    return tostring(err)
  end
end

--- Check if a buffer has meaningful content
--- @param bufnr integer|nil Buffer handle, or nil for the current buffer.
--- @return boolean has_content True if the buffer has nonempty content.
utils.buffer_has_content = function(bufnr)
  bufnr = bufnr or 0
  local lines = utils.get_lines(bufnr)
  return #lines > 1 or (#lines == 1 and lines[1] ~= "")
end

--- Extract priority and remaining text from a line
--- @param line string Task line to inspect.
--- @return {priority: string|nil, rest: string}|nil result Priority and remaining text, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
utils.extract_priority = function(line)
  local parsed, err = parser.parse(line)
  if err ~= nil or parsed == nil then return nil, err or "Could not parse task" end

  local priority = parsed.priority
  if priority then return { priority = "(" .. priority .. ")", rest = parsed.description } end

  return { rest = line }
end

--- Format a new todo entry with the current date
--- @param input string Task text entered by the user.
--- @return string|nil line Task line with a creation date, or nil on failure.
--- @return string|nil error Parse error, or nil on success.
utils.format_new_todo = function(input)
  local parsed, err = parser.parse(input)
  if err ~= nil or parsed == nil then return nil, err or "Could not parse task" end
  if parsed.date and parsed.date.creation then return input end

  parsed.date = parsed.date or {}
  parsed.date.creation = os.date(utils.DATE_FORMAT)
  return parser.build(parsed)
end

--- Canonical form of a path, or an empty string for a nameless buffer
--- @param path string|nil File path, or nil for an empty result.
--- @return string path Absolute path, or an empty string for a nameless buffer.
utils.abs_path = function(path)
  if not path or path == "" then return "" end

  local absolute = vim.fn.fnamemodify(path, ":p")
  local resolved = vim.uv.fs_realpath(absolute)
  if resolved then return resolved end

  local parent = vim.uv.fs_realpath(vim.fs.dirname(absolute))
  return parent and vim.fs.joinpath(parent, vim.fs.basename(absolute)) or absolute
end

--- Replace a file without exposing partial writes.
--- @param file_path string Destination file path.
--- @param lines string[] Lines to write.
--- @param format? TodoFileFormat Original file format, or nil to inspect the destination.
--- @return string|nil error Write error, or nil on success.
utils.write_file_atomic = function(file_path, lines, format)
  if not format then
    local source, source_err = utils.get_file_source(file_path)
    if source_err ~= nil or source == nil then return source_err or "could not read destination format" end
    format = source.format
  end

  local destination = utils.abs_path(file_path)
  local stat, err, stat_code = vim.uv.fs_stat(destination)
  if err ~= nil and stat_code ~= "ENOENT" then return err end

  local fd, temporary = vim.uv.fs_mkstemp(vim.fs.joinpath(vim.fs.dirname(destination), ".todotxt-XXXXXX"))
  if not fd then return temporary or "could not create temporary file" end

  local function cleanup()
    local removed, cleanup_err = vim.uv.fs_unlink(temporary)
    if not removed then vim.lsp.log.warn("[todotxt] temporary file cleanup failed: " .. tostring(cleanup_err)) end
  end

  --- @type boolean|nil
  local permissions_ok = true
  local permissions_err = nil ---@type string|nil
  if stat then
    permissions_ok, permissions_err = vim.uv.fs_fchmod(fd, stat.mode % 512)
  end

  local closed, close_err = vim.uv.fs_close(fd)
  if not permissions_ok or not closed then
    cleanup()
    return permissions_err or close_err or "could not prepare temporary file"
  end

  ---@param line string
  ---@return string
  local function encode_line(line) return (line:gsub("\n", "\0")) end
  local text = table.concat(vim.iter(lines):map(encode_line):totable(), format.separator)
  if #lines > 0 and format.final then text = text .. format.separator end
  if format.bom then text = "\239\187\191" .. text end

  local ok, write_result = pcall(vim.fn.writefile, text, temporary)
  if not ok or write_result ~= 0 then
    cleanup()
    return tostring(write_result)
  end

  local renamed
  renamed, err = vim.uv.fs_rename(temporary, destination)
  if not renamed then
    cleanup()
    return err or "could not replace destination file"
  end
end

--- Refresh a buffer after its file is written.
---@param buf integer Buffer to refresh.
---@param file_path string File that was written.
---@return string|nil error
local function refresh_persisted_buffer(buf, file_path)
  local stat = vim.uv.fs_stat(file_path)
  if not stat then return end

  local previous = saved_files[buf]
  vim.bo[buf].modified = false
  local autoread = vim.bo[buf].autoread
  vim.bo[buf].autoread = true

  local checked, check_err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("checktime") end)

  vim.bo[buf].autoread = autoread

  if not checked then
    saved_files[buf] = previous
    vim.bo[buf].modified = true
    return tostring(check_err)
  end

  saved_files[buf] = stat.mtime
end

--- Update every loaded buffer for a file, except `exclude_buf`
--- @param file_path string File whose buffers are updated.
--- @param lines string[] Replacement lines.
--- @param exclude_buf integer|nil Buffer to skip, or nil.
--- @param persisted boolean|nil Whether the lines were written to the file.
--- @return string|nil error Buffer update error, or nil on success.
utils.update_buffer_if_open = function(file_path, lines, exclude_buf, persisted)
  local target = utils.abs_path(file_path)
  local failure = nil ---@type string|nil
  local seen = {} ---@type table<integer, boolean>

  --- @param buf integer Buffer handle to check.
  ---@private
  local function sync(buf)
    if failure ~= nil then return end
    if buf == exclude_buf or seen[buf] or not vim.api.nvim_buf_is_valid(buf) then return end
    if not vim.api.nvim_buf_is_loaded(buf) then return end
    if utils.abs_path(vim.api.nvim_buf_get_name(buf)) ~= target then return end

    seen[buf] = true

    local ok, err = pcall(utils.set_lines, buf, lines)
    if not ok then
      failure = tostring(err)
      return
    end

    if persisted and saved_files[buf] ~= nil then failure = refresh_persisted_buffer(buf, file_path) end
  end

  sync(vim.api.nvim_get_current_buf())

  local existing = vim.fn.bufnr(file_path)
  if existing ~= -1 then sync(existing) end

  ---@param _ string
  ---@param state_info WindowParameters
  local function sync_window(_, state_info)
    if type(state_info) ~= "table" then return end
    sync(state_info.buf)
  end
  vim.iter(state):each(sync_window)

  return failure
end

--- Sort lines in the current buffer using a comparator
--- @param sorter fun(a: string, b: string): boolean Comparator for two task lines.
--- @return string|nil error Sort error, or nil on success.
utils.sort_table = function(sorter)
  local lines = utils.get_lines()
  local ok, err = pcall(table.sort, lines, sorter)
  if not ok then return tostring(err) end

  ok, err = pcall(utils.set_lines, 0, lines)
  if not ok then return tostring(err) end
end

--- Create a floating window
--- @param opts WindowOptions|nil Window options, including the title.
--- @return WindowParameters window Buffer and window handles.
utils.floating.create = function(opts)
  opts = opts or {}
  local buf = opts.buf and vim.api.nvim_buf_is_valid(opts.buf) and opts.buf or vim.api.nvim_create_buf(false, false)
  local width = math.floor(vim.o.columns * (opts.width or 0.75))
  local height = math.floor(vim.o.lines * (opts.height or 0.75))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    style = opts.style or "minimal",
    border = opts.border or "rounded",
    title = " " .. opts.title .. " ",
    title_pos = "center",
  })

  return { buf = buf, win = win }
end

--- Open or close a floating file window
--- @param file_path string File to open or save.
--- @param file "todotxt"|"donetxt" Window state to toggle.
--- @param title string|nil Window title, or nil for the default.
--- @return string|nil error Window, write, or hint error, or nil on success.
utils.floating.toggle = function(file_path, file, title)
  if vim.api.nvim_win_is_valid(state[file].win) then return utils.floating.close(file_path, file) end

  local ok, err = pcall(utils.floating.open, file_path, file, title or "todo.txt")
  if not ok or err ~= nil then
    err = tostring(err)
    vim.notify("Failed to open " .. file_path .. ": " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
    return err
  end

  local gt
  ok, gt = pcall(require, "todotxt.ghost_text")
  if ok and gt then
    err = gt.update()
    if err ~= nil then
      vim.notify("Failed to update priority hints: " .. err, vim.log.levels.ERROR, { title = "todo.txt" })
      return err
    end
  end
end

--- Save and hide an open floating window.
--- @param file_path string File to save before hiding.
--- @param file "todotxt"|"donetxt" Window state to close.
--- @return string|nil error Write error, or nil on success.
utils.floating.close = function(file_path, file)
  local buf = state[file].buf
  if vim.uv.fs_stat(file_path) or utils.buffer_has_content(buf) then
    local err = save_buffer(buf, file_path)
    if err ~= nil then return err end
  end

  vim.api.nvim_win_hide(state[file].win)
end

--- Open a file in a floating window, reusing an existing buffer if available.
--- @param file_path string File to display.
--- @param file "todotxt"|"donetxt" Window state to open.
--- @param title string Window title.
--- @return string|nil error Window error, or nil on success.
utils.floating.open = function(file_path, file, title)
  local ok, open_err = pcall(function()
    local existing = vim.fn.bufnr(file_path)

    if existing ~= -1 and vim.api.nvim_buf_is_valid(existing) then
      state[file] = utils.floating.create({ buf = existing, title = title })
    else
      state[file] = utils.floating.create({ buf = state[file].buf, title = title })

      vim.api.nvim_win_call(state[file].win, function()
        if vim.uv.fs_stat(file_path) then
          vim.api.nvim_cmd({ cmd = "edit", args = { file_path }, magic = { file = false, bar = false } }, {})
          state[file].buf = vim.api.nvim_get_current_buf()
        else
          vim.api.nvim_buf_set_name(0, file_path)
        end

        vim.bo.buflisted = false
      end)
    end

    track_file(state[file].buf, file_path)

    vim.keymap.set("n", "q", function()
      local err = save_buffer(0, file_path)
      if err ~= nil then return err end

      vim.cmd("quit")
    end, { buffer = state[file].buf, desc = "Close floating window" })
  end)

  if not ok then return tostring(open_err) end
end

--- Get a buffer, row, and line content
--- @param row integer|nil 0-indexed row, defaults to the cursor row
--- @return integer buf Current buffer handle.
--- @return integer start_row Zero-indexed row.
--- @return string line Text at the row.
utils.get_infos = function(row)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local start_row = row or (vim.api.nvim_win_get_cursor(win)[1] - 1)
  local line = utils.get_line(buf, start_row)

  return buf, start_row, line
end

--- Replace lines in a buffer. Defaults to the entire buffer.
--- @param buf integer Buffer to update.
--- @param lines string[] Replacement lines.
--- @param start_row? integer Zero-indexed start row. Defaults to zero.
--- @param end_row? integer Exclusive end row. Defaults to the end of the buffer.
utils.set_lines = function(buf, lines, start_row, end_row) vim.api.nvim_buf_set_lines(buf, start_row or 0, end_row or -1, false, lines) end

--- Replace a single line in a buffer.
--- @param buf integer Buffer to update.
--- @param row integer Zero-indexed row.
--- @param text string Replacement line.
utils.set_line = function(buf, row, text) utils.set_lines(buf, { text }, row, row + 1) end

--- Get lines from a buffer. Defaults to entire current buffer.
--- @param buf? integer Buffer handle. Defaults to the current buffer.
--- @param start_row? integer Zero-indexed start row. Defaults to zero.
--- @param end_row? integer Exclusive end row. Defaults to the end of the buffer.
--- @return string[] lines Lines in the requested range.
utils.get_lines = function(buf, start_row, end_row) return vim.api.nvim_buf_get_lines(buf or 0, start_row or 0, end_row or -1, false) end

--- Get a single line from a buffer.
--- @param buf integer Buffer handle.
--- @param row integer Zero-indexed row.
--- @return string line Text at the requested row.
utils.get_line = function(buf, row) return utils.get_lines(buf, row, row + 1)[1] end

--- Get the lines and loaded buffer for a file, if any
--- @param file_path string File path to read.
--- @return TodoFileSource|nil source Loaded lines and buffer, or nil on failure.
--- @return string|nil error Read error, or nil on success.
utils.get_file_source = function(file_path)
  local target = utils.abs_path(file_path)

  ---@param candidate integer
  ---@return boolean
  local function matches(candidate) return vim.api.nvim_buf_is_loaded(candidate) and utils.abs_path(vim.api.nvim_buf_get_name(candidate)) == target end
  local buf = vim.iter(vim.api.nvim_list_bufs()):find(matches)

  if buf then
    local lines = utils.get_lines(buf)
    if #lines == 1 and lines[1] == "" then lines = {} end
    local fileformat = vim.bo[buf].fileformat
    local separator = fileformat == "dos" and "\r\n" or (fileformat == "mac" and "\r" or "\n")
    return { lines = lines, buf = buf, format = { separator = separator, bom = vim.bo[buf].bomb, final = vim.bo[buf].endofline } }
  end

  local stat, err, code = vim.uv.fs_stat(file_path)
  if err ~= nil and code ~= "ENOENT" then return nil, err end
  if not stat then return { lines = {}, format = { separator = "\n", bom = false, final = true } } end

  local ok, raw = pcall(vim.fn.readfile, file_path, "b")
  if not ok then return nil, tostring(raw) end

  local bom = vim.startswith(raw[1] or "", "\239\187\191")
  if bom then raw[1] = raw[1]:sub(4) end
  local final = #raw > 1 and raw[#raw] == "" or (#raw == 1 and raw[1] == "" and not bom)
  local separator = #raw > 1 and vim.endswith(raw[1], "\r") and "\r\n" or "\n"
  if #raw > 1 and raw[#raw] == "" then table.remove(raw) end
  if #raw == 1 and raw[1] == "" and stat.size == 0 then raw = {} end
  if #raw == 1 and raw[1] == "" and bom and stat.size == 3 then raw = {} end

  ---@param i integer
  ---@param line string
  local function normalize(i, line)
    if i < #raw or final then raw[i] = line:gsub("\r$", "") end
  end
  vim.iter(raw):enumerate():each(normalize)

  return { lines = raw, format = { separator = separator, bom = bom, final = final } }
end

--- Get todo.txt lines and active buffer
--- @param config {todotxt: string} Configuration containing the todo file path.
--- @return TodoFileSource|nil source Todo lines and buffer, or nil on failure.
--- @return string|nil error Read error, or nil on success.
utils.get_todo_source = function(config) return utils.get_file_source(config.todotxt) end

--- Highlight todotxt syntax in input text for vim.ui.input
--- @param text string Task input to highlight.
--- @return table highlights Highlight spans for the input.
utils.highlight_input = function(text)
  local highlights = {}
  local map = {
    priority = "keyword",
    date = "comment",
    kv = "comment",
    project = "string",
    context = "type",
    comment = "comment",
  }

  local captures, err = require("todotxt.parser.ts").captures(text)
  if err ~= nil or captures == nil then
    vim.lsp.log.warn("[todotxt] input highlight failed: " .. (err or "Could not collect task captures"))
    return highlights
  end

  ---@param cap TodoCapture
  local function highlight(cap)
    local group = map[cap.name]
    if group then table.insert(highlights, {
      cap.col_start,
      cap.col_end,
      "@" .. group,
    }) end
  end

  vim.iter(captures):each(highlight)

  return highlights
end

return utils
