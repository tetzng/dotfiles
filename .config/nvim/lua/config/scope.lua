local M = {}
local api = vim.api
local paths = require("config.paths")
local running = {}

local function group(name)
  if running[name] then running[name](); return end
  if vim.bo.buftype ~= "" or vim.wo.diff or api.nvim_win_get_config(0).relative ~= "" then return end
  local win = api.nvim_get_current_win()
  local events = api.nvim_create_augroup("Reader" .. name, { clear = true })
  local state = {}
  function state.clear()
    if state.id then pcall(vim.fn.matchdelete, state.id, win); state.id = nil end
  end
  function state.stop()
    if not running[name] then return end
    running[name] = nil
    api.nvim_del_augroup_by_id(events)
    state.clear()
    if state.restore and api.nvim_win_is_valid(win) then state.restore(win) end
  end
  function state.watch(event, callback)
    api.nvim_create_autocmd(event, { group = events, callback = function()
      if api.nvim_get_current_win() == win then callback() end
    end })
  end
  running[name] = state.stop
  state.watch({ "BufLeave", "WinLeave", "WinNewPre" }, state.stop)
  return state
end

function M.toggle()
  local state = group("Scope")
  if not state then return end
  local options = vim.wo[0][0]
  local old_bar, old_list, old_chars = options.winbar, options.list, options.listchars
  local previous, relative
  local function update()
    local names, current = require("config.document").scope()
    if not names then state.stop(); return end
    if not state.restore then
      state.restore = function(win)
        local opts = vim.wo[win][0]
        opts.winbar, opts.list, opts.listchars = old_bar, old_list, old_chars
      end
      options.list = true
      local width = math.min(16, vim.fn.shiftwidth())
      local guide = vim.fn.strdisplaywidth("│") == 1 and "│" or "|"
      vim.opt_local.listchars:append({ leadmultispace = guide .. string.rep(" ", math.max(0, width - 1)), tab = guide .. " " })
    end
    local file = api.nvim_buf_get_name(0)
    if previous ~= file then
      local root = paths.git_root(file)
      relative = root and file:sub(#root + 2) or vim.fn.fnamemodify(file, ":~:.")
      previous = file
    end
    table.insert(names, 1, relative)
    local label = paths.display(table.concat(names, " › ")):gsub("%%", "%%%%")
    if options.winbar ~= "%< " .. label then options.winbar = "%< " .. label end
    state.clear()
    if current then
      vim.api.nvim_set_hl(0, "ReaderScope", { link = "Visual", default = true })
      state.id = vim.fn.matchaddpos("ReaderScope", { { current.row, current.col + 1, #current.name } })
    end
  end
  state.watch({ "CursorMoved", "BufFilePost", "InsertLeave", "TextChanged" }, update)
  update()
end

function M.whitespace()
  local state = group("Whitespace")
  if not state then return end
  local function refresh()
    state.clear()
    if api.nvim_get_mode().mode:match("^[iR]") then return end
    api.nvim_set_hl(0, "ReaderWhitespace", { link = "DiffDelete", default = true })
    state.id = vim.fn.matchadd("ReaderWhitespace", [[\s\+$\|　]])
  end
  state.watch("ModeChanged", refresh)
  refresh()
end

return M
