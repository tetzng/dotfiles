local M = {}
local api = vim.api
local entries = require("config.search.entries")
local navigation = require("config.navigation")
local MAX_BYTES = 8 * 1024 * 1024

local private = {
  [".ssh"] = true, [".gnupg"] = true, [".aws"] = true, [".kube"] = true,
  [".netrc"] = true, [".npmrc"] = true, [".pypirc"] = true, [".pgpass"] = true,
  [".git-credentials"] = true, [".password-store"] = true, [".docker"] = true,
  id_rsa = true, id_dsa = true, id_ecdsa = true, id_ed25519 = true,
}

local function sensitive(path)
  for part in path:lower():gmatch("[^/]+") do
    if private[part] or part:match("^%.env") or part:match("%.env$") or part:match("^%.?secrets?")
      or part:match("^%.?credentials?") or part:match("_history$") or part:match("%.key$")
      or part:match("%.pem$") or part:match("%.p12$") or part:match("%.pfx$") then return true end
  end
end

local function recent(add)
  local seen = {}
  local function file(path)
    if path == "" or sensitive(path) then return end
    path = vim.fn.fnamemodify(path, ":p")
    local actual = vim.uv.fs_realpath(path)
    if not actual or seen[actual] or sensitive(actual) or vim.fn.filereadable(path) == 0 then return end
    local stat = vim.uv.fs_stat(actual)
    if not stat or stat.type ~= "file" then return end
    seen[actual] = true
    add(entries.encode(path, 1, 1, vim.fn.fnamemodify(path, ":~:.")))
  end
  for _, item in ipairs(navigation.buffers()) do
    if item.visit > 0 then file(item.name) end
  end
  for _, path in ipairs(vim.v.oldfiles) do file(path) end
end

local function buffers(session, add)
  session.buffers = {}
  for _, item in ipairs(navigation.buffers()) do
    local buf, path = item.buf, item.name
    local modified = vim.bo[buf].modified
    if (session.mode ~= "modified" or modified) and (api.nvim_buf_is_loaded(buf) or vim.fn.filereadable(path) == 1) then
      session.buffers[buf] = path
      local name = path == "" and "[No Name]" or vim.fn.fnamemodify(path, ":~:.")
      local label = ("%d %s%s"):format(buf, modified and "[+] " or "", name)
      add(entries.encode(path, 1, 1, label, "b" .. buf))
    end
  end
end

local function lines(session, add)
  local buf = session.line_buf or api.nvim_get_current_buf()
  if not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then return "Line search needs a loaded text buffer." end
  local count = api.nvim_buf_line_count(buf)
  if count > 100000 or api.nvim_buf_get_offset(buf, count) > MAX_BYTES then
    return "Line search is limited to 100,000 lines and 8 MiB."
  end
  session.line_buf, session.tick = buf, api.nvim_buf_get_changedtick(buf)
  session.buffers = { [buf] = api.nvim_buf_get_name(buf) }
  local text = api.nvim_buf_get_lines(buf, 0, -1, false)
  assert(vim.fn.writefile(text, session.temp .. "/lines") == 0)
  for i, line in ipairs(text) do
    if not add(entries.encode("", i, 1, i .. ": " .. line, "b" .. buf)) then break end
  end
end

function M.prepare(session)
  local records, bytes = {}, 0
  local function add(record)
    bytes = bytes + #record + 1
    if bytes > MAX_BYTES then return false end
    records[#records + 1] = record
    return true
  end
  if session.mode == "recent" then recent(add)
  elseif session.mode == "lines" then
    local err = lines(session, add)
    if err then return err end
  else buffers(session, add) end
  if bytes > MAX_BYTES then records[#records + 1] = entries.message("Result limit reached (8 MiB).") end
  if #records == 0 then
    return ({ recent = "No recent files.", modified = "No modified buffers." })[session.mode] or "No buffers."
  end
  local input = assert(io.open(session.temp .. "/input", "wb"))
  local ok, err = input:write(table.concat(records, "\0"), "\0")
  assert(input:close())
  assert(ok, err)
end

function M.resolve(session, entry)
  local buf = tonumber((entry.tag or ""):match("^b(%d+)$"))
  if not buf or not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= ""
    or session.buffers[buf] ~= api.nvim_buf_get_name(buf) then return false end
  if session.line_buf then
    if not api.nvim_buf_is_loaded(buf) or api.nvim_buf_get_changedtick(buf) ~= session.tick then return false end
  elseif not vim.bo[buf].buflisted or (session.mode == "modified" and not vim.bo[buf].modified)
    or (not api.nvim_buf_is_loaded(buf) and vim.fn.filereadable(entry.path) == 0) then return false end
  entry.bufnr, entry.path = buf, nil
  return true
end

return M
