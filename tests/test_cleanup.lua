local test = require("mini.test")
local utils = dofile("tests/utils.lua")
local eq = test.expect.equality
local T = test.new_set()

T["cleanup preserves unrelated files"] = function()
  local original = test.new_set
  local hooks ---@type {pre_case: fun(), post_case: fun(), post_once: fun()}|nil
  ---@param opts {hooks: {pre_case: fun(), post_case: fun(), post_once: fun()}}
  local function capture(opts)
    hooks = opts.hooks
    return original(opts)
  end

  rawset(test, "new_set", capture)
  local child = utils.new_child_set()

  rawset(test, "new_set", original)

  local dir = vim.fn.tempname()

  vim.fn.mkdir(dir, "p")
  local sentinel = vim.fs.joinpath(dir, "test_unrelated")

  vim.fn.writefile({ "keep" }, sentinel)
  assert(hooks)
  hooks.pre_case()
  child.api.nvim_set_current_dir(dir)
  hooks.post_case()
  local exists = vim.uv.fs_stat(sentinel) ~= nil

  hooks.post_once()
  vim.fn.delete(dir, "rf")
  eq(exists, true)
end

T["child startup failure restores the environment and removes its directory"] = function()
  local original_set, original_child = test.new_set, test.new_child_neovim
  local hooks ---@type {pre_case: fun(), post_case: fun(), post_once: fun()}|nil
  local temp_path = nil ---@type string|nil
  ---@param opts {hooks: {pre_case: fun(), post_case: fun(), post_once: fun()}}
  local function capture(opts)
    hooks = opts.hooks
    return original_set(opts)
  end

  rawset(test, "new_set", capture)

  rawset(test, "new_child_neovim", function()
    return {
      restart = function()
        temp_path = vim.env.TODOTXT_TEST_DIR
        error("startup failed")
      end,

      stop = function() end,
    }
  end)

  local previous = vim.env.TODOTXT_TEST_DIR
  vim.env.TODOTXT_TEST_DIR = "previous-value"
  utils.new_child_set()
  rawset(test, "new_set", original_set)
  rawset(test, "new_child_neovim", original_child)
  assert(hooks)

  local ok, err = pcall(hooks.pre_case)
  local restored = vim.env.TODOTXT_TEST_DIR
  vim.env.TODOTXT_TEST_DIR = previous
  eq(ok, false)
  assert(tostring(err):find("startup failed", 1, true))
  eq(restored, "previous-value")
  assert(temp_path and not vim.uv.fs_stat(temp_path))
end

T["cleanup reports a directory stat failure"] = function()
  local original = test.new_set
  local hooks ---@type {pre_case: fun(), post_case: fun(), post_once: fun()}|nil
  ---@param opts {hooks: {pre_case: fun(), post_case: fun(), post_once: fun()}}
  local function capture(opts)
    hooks = opts.hooks
    return original(opts)
  end

  rawset(test, "new_set", capture)
  local child = utils.new_child_set()

  rawset(test, "new_set", original)
  assert(hooks)
  hooks.pre_case()
  local dir = child.lua_get("vim.env.TODOTXT_TEST_DIR") ---@type string
  local stat = vim.uv.fs_stat

  rawset(vim.uv, "fs_stat", function(path, ...)
    if path == dir then return nil, "injected stat failure", "EACCES" end

    return stat(path, ...)
  end)

  local ok, err = pcall(hooks.post_case)

  rawset(vim.uv, "fs_stat", stat)
  hooks.post_once()
  vim.fn.delete(dir, "rf")

  eq(ok, false)
  assert(tostring(err):find("injected stat failure", 1, true))
end

T["cleanup removes files and directories and ignores missing paths"] = function()
  local child = test.new_child_neovim()
  local dir = vim.fn.tempname()
  local file = vim.fs.joinpath(dir, "task.txt")
  local nested = vim.fs.joinpath(dir, "nested")
  local missing = vim.fs.joinpath(dir, "missing")

  vim.fn.mkdir(nested, "p")
  vim.fn.writefile({ "task" }, file)
  child.start()
  local ok, err = pcall(utils.cleanup_files, child, file, nested, missing)
  local exists = { file = vim.uv.fs_stat(file) ~= nil, nested = vim.uv.fs_stat(nested) ~= nil }

  child.stop()
  vim.fn.delete(dir, "rf")

  if not ok then error(err) end

  eq(exists, { file = false, nested = false })
end

return T
