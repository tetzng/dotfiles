local M = {}
local paths = require("config.paths")
local files = require("config.files")
local initialized, enabled = false, false
local original
---@type ReaderFeatureOptions
local options = require("config.preferences").initial("statusline")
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
  local cwd = vim.b[buf].reader_repo_root or vim.fn.getcwd(win)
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

local function details(buf, available, row, position)
  local bo, fields = vim.bo[buf], {}
  if bo.buftype == "" and available >= 50 then
    local size = files.large_size(buf)
    if size then
      fields[#fields + 1] = size >= 1024 * 1024 and ("%.1f MiB"):format(size / 1024 / 1024)
        or ("%d KiB"):format(math.ceil(size / 1024))
    end
    if bo.fileencoding ~= "" and bo.fileencoding ~= "utf-8" then fields[#fields + 1] = bo.fileencoding end
    if bo.fileformat == "dos" then fields[#fields + 1] = "CRLF" end
    fields[#fields + 1] = ("%d%%"):format(math.floor(100 * row / vim.api.nvim_buf_line_count(buf)))
  end
  if available >= 80 and bo.filetype ~= "" then fields[#fields + 1] = paths.display(bo.filetype) end
  fields[#fields + 1] = position
  return table.concat(fields, "  ")
end

function M.render()
  local win = tonumber(vim.g.statusline_winid) or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then return "" end
  local buf = vim.api.nvim_win_get_buf(win)
  local active = win == (tonumber(vim.g.actual_curwin) or vim.api.nvim_get_current_win())
  local available = vim.api.nvim_win_get_width(win)
  local modified, readonly = vim.bo[buf].modified and " [+]" or "", vim.bo[buf].readonly and " [RO]" or ""
  local flags = modified .. readonly
  local cursor = vim.api.nvim_win_get_cursor(win)
  local position = string.format("%d:%d", cursor[1], cursor[2] + 1)
  local recording = active and vim.fn.reg_recording() or ""
  local mode = recording ~= "" and "REC @" .. recording or active and available >= 60 and mode_label() or ""
  local name = label(buf, win)
  local git = active and available >= 100 and git_label(buf) or ""
  local right = details(buf, available, cursor[1], position)
  local prefix = mode ~= "" and " " .. mode .. " " or ""
  local extra = git ~= "" and "  " .. git or ""
  local fixed = width(prefix .. flags .. extra .. right) + 4
  if fixed + math.min(width(name), 16) > available then
    extra = ""
    fixed = width(prefix .. flags .. right) + 4
  end
  if fixed + math.min(width(name), 16) > available then
    right = position
    fixed = width(prefix .. flags .. right) + 4
  end
  if fixed + math.min(width(name), 10) > available then
    prefix = ""
    fixed = width(flags .. right) + 4
  end
  if fixed + math.min(width(name), 10) > available then
    right = ""
    fixed = width(flags) + 2
  end
  name = tail(name, math.max(available - fixed, 0))
  local group = active and "%#ReaderStatus#" or "%#ReaderStatusInactive#"
  local mode_group = recording ~= "" and "%#ReaderStatusRecording#" or "%#ReaderStatusMode#"
  local mode_part = prefix ~= "" and mode_group .. literal(prefix) or ""
  if readonly ~= "" and active then readonly = "%#ReaderStatusReadonly#" .. readonly .. group end
  return mode_part .. group .. " " .. literal(name .. modified) .. readonly .. literal(extra)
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
  vim.api.nvim_set_hl(0, "ReaderStatusRecording", { fg = palette.mode, bg = colors.red, bold = true })
  vim.api.nvim_set_hl(0, "ReaderStatusReadonly", { fg = colors.yellow, bg = palette.base, bold = true })
end

local function apply(value)
  enabled = value
  if value then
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
  if opts ~= nil then options = require("config.preferences").resolve("statusline", opts) end
  highlights()
  if initialized then apply(options.enabled); return end
  initialized = true
  original = { statusline = vim.go.statusline, laststatus = vim.o.laststatus, showmode = vim.o.showmode }
  local group = vim.api.nvim_create_augroup("ReaderStatusline", { clear = true })
  require("config.theme").on_change(group, highlights)
  vim.api.nvim_create_autocmd({ "BufEnter", "BufFilePost" }, { group = group, callback = function(event)
    if vim.bo[event.buf].buftype == "" then
      vim.b[event.buf].reader_repo_root = paths.git_root(vim.api.nvim_buf_get_name(event.buf))
    end
  end })
  vim.api.nvim_create_autocmd({ "RecordingEnter", "RecordingLeave" },
    { group = group, callback = vim.schedule_wrap(function() vim.cmd.redrawstatus() end) })
  vim.api.nvim_create_user_command("StatuslineToggle", function() apply(not enabled) end,
    { desc = "Toggle reader statusline" })
  apply(options.enabled)
end

return M
