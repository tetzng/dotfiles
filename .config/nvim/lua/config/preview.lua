local M = {}
local api = vim.api
local files = require("config.files")

local function warn(message)
  vim.notify(message, vim.log.levels.WARN)
end

local function show(filetype, text)
  local buf = api.nvim_create_buf(false, true)
  local bo = vim.bo[buf]
  bo.bufhidden, bo.undofile = "wipe", false
  api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text:gsub("\n$", ""), "\n", { plain = true }))
  bo.modifiable, bo.modified, bo.readonly = false, false, true
  if not files.large_size(buf) then bo.filetype = filetype end
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, "<Cmd>close<CR>", { buffer = buf, silent = true, desc = "Close preview" })
  end
  api.nvim_open_win(buf, true, { split = "below" })
end

local function text(buf, from)
  local lines = api.nvim_buf_get_lines(buf, from, -1, false)
  if #lines == 0 or (#lines == 1 and lines[1] == "" and from == 0 and vim.fn.wordcount().bytes == 0) then
    return ""
  end
  return table.concat(lines, "\n") .. (vim.bo[buf].endofline and "\n" or "")
end

function M.disk()
  local path = api.nvim_buf_get_name(0)
  local stat = vim.uv.fs_stat(path)
  if vim.bo.buftype ~= "" or vim.bo.binary or not stat or stat.type ~= "file" then
    return warn("DiffDisk needs a regular text file.")
  end
  if stat.size > files.max_bytes or files.large_size(0) then return warn("File too large for DiffDisk.") end
  local encoding = vim.bo.fileencoding ~= "" and vim.bo.fileencoding or vim.o.encoding
  if not encoding:match("^[%w._-]+$") then return warn("Unsupported file encoding for DiffDisk.") end
  local source = ("++edit ++enc=%s ++ff=%s %s"):format(encoding, vim.bo.fileformat, path)
  local buf = api.nvim_create_buf(false, true)
  local ok, disk = pcall(api.nvim_buf_call, buf, function()
    vim.cmd.read({ args = { source }, mods = { noautocmd = true, silent = true, keepalt = true },
      magic = { file = false, bar = false } })
    return text(buf, 1)
  end)
  api.nvim_buf_delete(buf, { force = true })
  if not ok then return warn("Could not read the file on disk.") end
  local current = text(0, 0)
  if disk:find("\0", 1, true) or current:find("\0", 1, true) then return warn("Binary content cannot be compared.") end
  local diff = vim.text.diff(disk, current, { ctxlen = 3, algorithm = "histogram" })
  if diff == "" then return vim.notify("Buffer text matches the file on disk.") end
  show("diff", "--- Disk\n+++ Buffer\n" .. diff)
end

function M.json()
  if vim.bo.buftype ~= "" or vim.bo.binary then return warn("JsonPreview needs a text buffer.") end
  if vim.fn.executable("jq") ~= 1 then return warn("JsonPreview requires jq.") end
  local buf, tick = api.nvim_get_current_buf(), api.nvim_buf_get_changedtick(0)
  local limit = 8 * 1024 * 1024
  if api.nvim_buf_get_offset(buf, api.nvim_buf_line_count(buf)) > limit then return warn("JSON exceeds 8 MiB.") end
  local output, bytes = {}, 0
  local input = text(buf, 0)
  vim.uv.update_time()
  vim.system({ "jq", "-M", "--indent", "2", "." }, {
    stdin = input, timeout = 2000, stderr = false,
    stdout = function(_, data)
      if not data then return end
      bytes = bytes + #data
      if bytes <= limit then output[#output + 1] = data end
    end,
  }, vim.schedule_wrap(function(result)
    if api.nvim_get_current_buf() ~= buf or api.nvim_buf_get_changedtick(buf) ~= tick then return end
    if bytes > limit then return warn("Formatted JSON exceeds 8 MiB.") end
    if result.code ~= 0 or bytes == 0 then return warn("Could not format JSON. Check the current buffer.") end
    show("json", table.concat(output))
  end))
end

return M
