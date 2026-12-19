local M = {}
local tree = require("config.explorer.tree")
local INTERVAL_MS, MAX_CHECKS = 700, 16
local timer

function M.start(current, render, check_buffers)
  if timer then return end
  local active, running = vim.uv.new_timer(), 0
  timer = active
  local function check(view, path, result)
    local function valid()
      return active == timer and view.cache[path] == result and current() == view
    end
    local function finish()
      result.checking, running = nil, running - 1
    end
    result.checking, running = true, running + 1
    tree.stamp(path, function(stamp)
      if not valid() or result.stamp == stamp then finish(); return end
      tree.read(path, function(entries, err, limited)
        finish()
        if not valid() then return end
        result.stamp = stamp
        if err == result.error and limited == result.limited and vim.deep_equal(entries, result.entries) then return end
        result.entries, result.error, result.limited = entries, err, limited
        render(view)
      end)
    end)
  end
  active:start(INTERVAL_MS, INTERVAL_MS, vim.schedule_wrap(function()
    if active ~= timer then return end
    local view = current()
    if not view or not view.directories then return end
    check_buffers(view, MAX_CHECKS)
    for _ = 1, math.min(MAX_CHECKS - running, #view.directories) do
      view.next_check = (view.next_check or 0) % #view.directories + 1
      local path = view.directories[view.next_check]
      local result = view.cache[path]
      if result and not result.loading and not result.checking then check(view, path, result) end
    end
  end))
end

function M.stop()
  if not timer then return end
  timer:stop()
  timer:close()
  timer = nil
end

return M
