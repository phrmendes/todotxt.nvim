local test = require("mini.test")
local utils = dofile("tests/utils.lua")
local eq = test.expect.equality
local child, T = utils.new_child_set()

T["generated help exposes public functions only"] = function()
  ---@type string[]
  local tags = child.lua([[
    local path = vim.fs.joinpath(vim.env.TODOTXT_TEST_DIR, "help", "todotxt.txt")
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    MiniDoc.generate({ "lua/todotxt/init.lua" }, path)
    local help = table.concat(vim.fn.readfile(path), "\n")
    local tags = vim.iter(help:gmatch("%*([%w_.]+%(%))%*")):totable()
    table.sort(tags)
    return tags
  ]])

  eq(tags, {
    "todotxt.capture()",
    "todotxt.cycle_priority()",
    "todotxt.move_done_tasks()",
    "todotxt.setup()",
    "todotxt.sort_by_metadata()",
    "todotxt.sort_tasks()",
    "todotxt.sort_tasks_by_context()",
    "todotxt.sort_tasks_by_due_date()",
    "todotxt.sort_tasks_by_priority()",
    "todotxt.sort_tasks_by_project()",
    "todotxt.toggle_donetxt()",
    "todotxt.toggle_ghost_text()",
    "todotxt.toggle_todo_state()",
    "todotxt.toggle_todotxt()",
  })
end

return T
