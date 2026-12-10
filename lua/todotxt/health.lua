---
--- Health check for todotxt.nvim plugin
---
--- ==============================================================================
--- @module "todotxt.health"

local health = {}

--- Run health checks for todotxt.nvim
function health.check()
  vim.health.start("todotxt.nvim")
  if vim.fn.has("nvim-0.13") == 1 then
    vim.health.ok("Neovim 0.13 or newer")
  else
    vim.health.error("Neovim 0.13 or newer is required")
  end

  if type(package.loaded["todotxt"]) ~= "table" then
    vim.health.warn("Plugin not configured - run require('todotxt').setup()")
    return
  end

  local config = require("todotxt").config
  if not config or not config.todotxt then
    vim.health.warn("Plugin not configured - run require('todotxt').setup()")
    return
  end

  if vim.uv.fs_stat(config.todotxt) then
    vim.health.ok("todo.txt file exists: " .. config.todotxt)
  else
    vim.health.warn("todo.txt file not found: " .. config.todotxt)
  end

  if vim.uv.fs_stat(config.donetxt) then
    vim.health.ok("done.txt file exists: " .. config.donetxt)
  else
    vim.health.warn("done.txt file not found: " .. config.donetxt)
  end

  local ok, available = pcall(vim.treesitter.language.add, "todotxt")
  if ok and available then
    vim.health.ok("todotxt Tree-sitter parser is available")
    return
  end

  if config.parser == "ts" then
    vim.health.error("todotxt Tree-sitter parser is required for the selected backend")
    return
  end

  vim.health.info("todotxt Tree-sitter parser is optional for the regex backend")
end

return health
