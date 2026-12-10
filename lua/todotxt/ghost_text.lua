---
--- Ghost text display for priority-based hints in todo.txt buffers.
---
--- ==============================================================================
--- @module "todotxt.ghost_text"

local parser = require("todotxt.parser")
local utils = require("todotxt.utils")

local ghost_text = {}

local default_config = {
  enable = false,
  mappings = {
    ["(A)"] = "today",
    ["(B)"] = "tomorrow",
    ["(C)"] = "this week",
  },
  prefix = " ",
  highlight = "Comment",
  namespace_id = nil,
}

local cfg = {} ---@type GhostTextOptions

--- Initialize ghost text module with configuration options
--- @param opts GhostTextOptions? Configuration options
--- @return nil
ghost_text.setup = function(opts)
  ghost_text.disable()
  cfg = vim.tbl_deep_extend("force", default_config, opts or {})

  if cfg.enable then
    cfg.namespace_id = vim.api.nvim_create_namespace("todotxt_ghost_text")
    ghost_text.create_autocmds()
  end
end

--- Update ghost text display for current buffer based on priority patterns
--- @return string|nil error Parse error, or nil on success.
ghost_text.update = function()
  if not cfg.enable or not cfg.namespace_id then return end

  local bufnr = vim.api.nvim_get_current_buf()
  local lines = utils.get_lines(bufnr)
  local marks = {} ---@type {row: integer, text: string}[]
  local failure = nil ---@type string|nil

  ---@param i integer
  ---@param line string
  local function collect(i, line)
    if failure ~= nil then return end

    local parsed, err = parser.parse(line)
    if err ~= nil or parsed == nil then
      failure = err or "Could not parse task"
      return
    end

    local priority = parsed.priority
    if not priority then return end

    local text = cfg.mappings["(" .. priority .. ")"]
    if text then table.insert(marks, { row = i - 1, text = text }) end
  end

  vim.iter(lines):enumerate():each(collect)
  if failure ~= nil then return failure end

  vim.api.nvim_buf_clear_namespace(bufnr, cfg.namespace_id, 0, -1)

  ---@param mark {row: integer, text: string}
  local function apply(mark)
    vim.api.nvim_buf_set_extmark(bufnr, cfg.namespace_id, mark.row, 0, {
      virt_text = { { cfg.prefix .. mark.text, cfg.highlight } },
      virt_text_pos = "eol",
    })
  end
  vim.iter(marks):each(apply)
end

--- Create autocommands for automatic ghost text updates on todo.txt files
--- @return nil
ghost_text.create_autocmds = function()
  local augroup = vim.api.nvim_create_augroup("TodoTxtGhostText", { clear = true })

  vim.api.nvim_create_autocmd({ "BufEnter", "TextChanged", "TextChangedI" }, {
    desc = "Update todo.txt priority hints",
    group = augroup,
    pattern = "*.txt",

    callback = function()
      if vim.bo.filetype ~= "todotxt" then return end

      local err = ghost_text.update()
      if err ~= nil then vim.notify("Failed to update priority hints: " .. err, vim.log.levels.ERROR, { title = "todo.txt" }) end
    end,
  })
end

--- Enable ghost text display and set up autocommands
--- @return string|nil error Parse error, or nil on success.
ghost_text.enable = function()
  cfg.enable = true

  if not cfg.namespace_id then cfg.namespace_id = vim.api.nvim_create_namespace("todotxt_ghost_text") end
  ghost_text.create_autocmds()

  return ghost_text.update()
end

--- Disable ghost text display and clear existing extmarks
--- @return nil
ghost_text.disable = function()
  cfg.enable = false
  pcall(vim.api.nvim_del_augroup_by_name, "TodoTxtGhostText")

  if cfg.namespace_id then
    local namespace = cfg.namespace_id

    assert(namespace)

    ---@param bufnr integer
    local function clear(bufnr)
      if vim.api.nvim_buf_is_loaded(bufnr) then vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1) end
    end
    vim.iter(vim.api.nvim_list_bufs()):each(clear)
  end
end

--- Toggle ghost text display between enabled and disabled states
--- @return string|nil error Parse error, or nil on success.
ghost_text.toggle = function()
  if cfg.enable then
    ghost_text.disable()
    return
  end

  return ghost_text.enable()
end

return ghost_text
