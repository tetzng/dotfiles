local M = {}
local api = vim.api
local initialized = false
local MAX_RECENT = 100
local recent = {}

local function visit(event)
  if vim.bo[event.buf].buftype ~= "" then return end
  vim.b[event.buf].reader_visit = vim.uv.hrtime()
  local path = api.nvim_buf_get_name(event.buf)
  if path == "" or path == recent[1] then return end
  for i, previous in ipairs(recent) do
    if previous == path then table.remove(recent, i); break end
  end
  table.insert(recent, 1, path)
  recent[MAX_RECENT + 1] = nil
end

function M.recent_files()
  return vim.list_slice(recent)
end

local function search_command(name, mode)
  api.nvim_create_user_command(name, function(command)
    require("config.search")[mode]({ cwd = command.args, ignored = command.bang })
  end, { nargs = "?", bang = true, complete = "dir", desc = "Search with preview (! includes ignored files)" })
end

function M.setup()
  if initialized then return end
  initialized = true
  require("config.explorer.buffers").setup()
  local visits = api.nvim_create_augroup("ReaderVisits", { clear = true })
  api.nvim_create_autocmd({ "BufEnter", "BufFilePost" }, { group = visits, callback = visit })
  api.nvim_create_autocmd("BufReadPost", {
    group = visits,
    callback = function(event)
      local buf, opts = event.buf, vim.bo[event.buf]
      if buf ~= api.nvim_get_current_buf() or opts.buftype ~= "" or opts.binary or vim.wo.diff
        or opts.filetype:find("commit") or opts.filetype == "gitrebase" then return end
      local mark = api.nvim_buf_get_mark(buf, '"')
      if mark[1] >= 1 and mark[1] <= api.nvim_buf_line_count(buf) then api.nvim_win_set_cursor(0, mark) end
    end,
  })

  search_command("SearchFiles", "files")
  search_command("SearchGrep", "grep")
  search_command("SearchLiteral", "literal")
  api.nvim_create_user_command("SearchExtension", function(command)
    require("config.search").grep({ extension = command.args, ignored = command.bang })
  end, { nargs = 1, bang = true, desc = "Search text in files with one extension" })
  api.nvim_create_user_command("SearchNotes", function(command)
    require("config.search").grep({ query = [[\b(TODO|FIXME|NOTE)\b]], cwd = command.args, ignored = command.bang })
  end, { nargs = "?", bang = true, complete = "dir", desc = "Find TODO, FIXME and NOTE markers" })

  api.nvim_create_user_command("ReaderPin", function() require("config.project").toggle() end, { desc = "Toggle a project pin" })
  api.nvim_create_user_command("ReaderSessionSave", function() require("config.session").save() end, { desc = "Save project splits" })
  api.nvim_create_user_command("ReaderSessionRestore", function() require("config.session").restore() end, { desc = "Reopen project splits in a new tab" })

  api.nvim_create_user_command("DiffDisk", function() require("config.preview").disk() end,
    { desc = "Compare the current buffer with its file on disk" })
  api.nvim_create_user_command("JsonPreview", function() require("config.preview").json() end,
    { desc = "Preview formatted JSON from the current buffer" })

  api.nvim_create_user_command("Explorer", function(command)
    local explorer = require("config.explorer")
    if command.args == "" then explorer.toggle() else explorer.open({ cwd = command.args }) end
  end, { nargs = "?", complete = "dir", desc = "Toggle file explorer or open a directory" })
  api.nvim_create_user_command("ExplorerReveal", function() require("config.explorer").reveal() end,
    { desc = "Reveal current file in explorer" })
  api.nvim_create_user_command("ExplorerRestore", function() require("config.explorer").restore() end,
    { desc = "Restore a file from Explorer trash" })
  api.nvim_create_user_command("ExplorerIconsToggle", function() require("config.explorer").toggle_icons() end,
    { desc = "Toggle Nerd Font explorer icons" })
  api.nvim_create_user_command("ExplorerGitToggle", function() require("config.explorer").toggle_git() end,
    { desc = "Toggle saved Git status in Explorer" })

  api.nvim_create_user_command("MarkdownToggle", function() require("config.markdown").toggle() end,
    { desc = "Toggle Markdown decoration in this buffer" })
  if require("config.preferences").initial("markdown").enabled then
    api.nvim_create_autocmd("FileType", {
      group = api.nvim_create_augroup("ReaderLazyMarkdown", { clear = true }),
      pattern = "markdown", once = true,
      callback = function() require("config.markdown").setup() end,
    })
  end
end

return M
