-- All labels are data. Only this module supplies statusline formatting codes.
local M = {}
local paths = require("config.paths")
local initialized, enabled = false, false
local original
---@type ReaderFeatureOptions
local options = { enabled = true }
local expression = "%!v:lua.require('config.statusline').render()"

local function literal(text)
  return paths.display(tostring(text)):gsub("%%", "%%%%")
end

local function width(text)
  return vim.fn.strdisplaywidth(text)
end

local function tail(text, limit)
  if width(text) <= limit then return text end
  if limit <= 0 then return "" end
  local count = vim.fn.strchars(text)
  while count > 0 and width(text) > limit - 1 do
    text = vim.fn.strcharpart(text, 1)
    count = count - 1
  end
  return "…" .. text
end

local function mode_label()
  local mode = vim.api.nvim_get_mode().mode
  if mode:sub(1, 1) == "i" then return "INSERT" end
  if mode:sub(1, 1) == "R" then return "REPLACE" end
  if mode:sub(1, 1) == "c" then return "COMMAND" end
  if mode == "v" or mode == "V" or mode == "\22" then return "VISUAL" end
  if mode == "s" or mode == "S" or mode == "\19" then return "SELECT" end
  if mode:sub(1, 1) == "t" then return "TERMINAL" end
  return "NORMAL"
end

local function label(buf, win)
  local bo = vim.bo[buf]
  if bo.filetype == "explorer" then return "Explorer" end
  if bo.buftype == "terminal" then return "Terminal" end
  if bo.buftype == "quickfix" then return "Quickfix" end
  if bo.buftype == "help" then return "Help: " .. vim.fs.basename(vim.api.nvim_buf_get_name(buf)) end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return "[No Name]" end
  local cwd = vim.fn.getcwd(win)
  local prefix = cwd == "/" and "/" or cwd .. "/"
  if name:sub(1, #prefix) == prefix then name = name:sub(#prefix + 1) end
  return paths.display(name)
end

local function git_label(buf)
  local git = vim.b[buf].reader_git
  if type(git) ~= "table" or type(git.branch) ~= "string" or git.branch == "" then return "" end
  local text = paths.display(git.branch)
  local counts = {}
  for _, item in ipairs({ { "added", "+" }, { "changed", "~" }, { "removed", "-" } }) do
    local count = git[item[1]]
    if type(count) == "number" and count > 0 then counts[#counts + 1] = item[2] .. math.floor(count) end
  end
  return text .. (#counts > 0 and " " .. table.concat(counts, " ") or "")
end

function M.render()
  local win = tonumber(vim.g.statusline_winid) or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then return "" end
  local buf = vim.api.nvim_win_get_buf(win)
  local active = win == (tonumber(vim.g.actual_curwin) or vim.api.nvim_get_current_win())
  local available = vim.api.nvim_win_get_width(win)
  local flags = (vim.bo[buf].modified and " [+]" or "") .. (vim.bo[buf].readonly and " [RO]" or "")
  local cursor = vim.api.nvim_win_get_cursor(win)
  local position = string.format("%d:%d", cursor[1], cursor[2] + 1)
  local mode = active and available >= 60 and mode_label() or ""
  local name = label(buf, win)
  local filetype = available >= 80 and paths.display(vim.bo[buf].filetype) or ""
  local git = active and available >= 100 and git_label(buf) or ""
  local right = (filetype ~= "" and filetype .. "  " or "") .. position
  local prefix = mode ~= "" and " " .. mode .. " " or ""
  local extra = git ~= "" and "  " .. git or ""
  -- Drop supplementary information before shortening the filename.
  local fixed = width(prefix .. flags .. extra .. right) + 4
  if fixed + math.min(width(name), 16) > available then
    extra, filetype = "", ""
    right = position
    fixed = width(prefix .. flags .. right) + 4
  end
  if fixed + math.min(width(name), 10) > available then
    prefix = ""
    fixed = width(flags .. right) + 4
  end
  if fixed >= available then
    right = ""
    fixed = width(flags) + 2
  end
  name = tail(name, math.max(available - fixed, 0))
  local group = active and "ReaderStatus" or "ReaderStatusInactive"
  local mode_part = prefix ~= "" and "%#ReaderStatusMode#" .. literal(prefix) or ""
  return mode_part .. "%#" .. group .. "# " .. literal(name .. flags .. extra)
    .. "%=" .. literal(right ~= "" and " " .. right .. " " or "")
end

local function highlights()
  local light = vim.o.background == "light"
  local colors = require("config.theme").palette()
  local palette = { text = colors.text, base = light and colors.crust or colors.surface0,
    inactive = colors.mantle, muted = light and colors.subtext0 or colors.overlay2,
    accent = colors.mauve, mode = colors.base }
  vim.api.nvim_set_hl(0, "ReaderStatus", { fg = palette.text, bg = palette.base })
  vim.api.nvim_set_hl(0, "ReaderStatusInactive", { fg = palette.muted, bg = palette.inactive })
  vim.api.nvim_set_hl(0, "ReaderStatusMode", { fg = palette.mode, bg = palette.accent, bold = true })
end

local function apply(value)
  enabled = value
  if value then
    -- The reader is the default for editor windows. Explorer and other special
    -- windows own their local labels, even when the toggle runs from there.
    vim.o.laststatus, vim.o.showmode, vim.go.statusline = 2, false, expression
  else
    if vim.go.statusline == expression then vim.go.statusline = original.statusline end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.wo[win].statusline == expression then vim.wo[win].statusline = "" end
    end
    if vim.o.laststatus == 2 then vim.o.laststatus = original.laststatus end
    if not vim.o.showmode then vim.o.showmode = original.showmode end
  end
end

function M.status()
  return { enabled = enabled, options = vim.deepcopy(options), installed = vim.go.statusline == expression }
end

---@param opts? ReaderFeatureOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  options = require("config.preferences").resolve("statusline", opts)
  highlights()
  if initialized then apply(options.enabled); return end
  initialized = true
  original = { statusline = vim.go.statusline, laststatus = vim.o.laststatus, showmode = vim.o.showmode }
  local group = vim.api.nvim_create_augroup("ReaderStatusline", { clear = true })
  vim.api.nvim_create_autocmd({ "ColorScheme", "OptionSet" }, {
    group = group,
    callback = function(ev)
      if ev.event == "ColorScheme" or ev.match == "background" then highlights() end
    end,
  })
  vim.api.nvim_create_user_command("StatuslineToggle", function() apply(not enabled) end,
    { desc = "Toggle reader statusline" })
  apply(options.enabled)
end

return M
