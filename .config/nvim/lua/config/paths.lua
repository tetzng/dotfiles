local M = {}

local private = {
  [".ssh"] = true, [".gnupg"] = true, [".aws"] = true, [".kube"] = true,
  [".netrc"] = true, [".npmrc"] = true, [".pypirc"] = true, [".pgpass"] = true,
  [".git-credentials"] = true, [".password-store"] = true, [".docker"] = true,
  id_rsa = true, id_dsa = true, id_ecdsa = true, id_ed25519 = true,
}

function M.sensitive(path)
  for part in path:lower():gmatch("[^/]+") do
    if private[part] or part:match("^%.env") or part:match("%.env$") or part:match("^%.?secrets?")
      or part:match("^%.?credentials?") or part:match("_history$") or part:match("%.key$")
      or part:match("%.pem$") or part:match("%.p12$") or part:match("%.pfx$") then return true end
  end
  return false
end

function M.history_file(name, root)
  if name == "" or M.sensitive(name) then return end
  local real = vim.uv.fs_realpath(name)
  if not real or M.sensitive(real) then return end
  if root and not vim.startswith(real, root == "/" and "/" or root .. "/") then return end
  local stat = vim.uv.fs_stat(real)
  if stat and stat.type == "file" and vim.fn.filereadable(real) == 1 then return real end
end

function M.searchable(mode, root, name)
  if mode == "pins" then return root and M.history_file(name, root) == name end
  if mode == "jumps" or mode == "recent" then return M.history_file(name) ~= nil end
  return true
end

function M.display(text)
  local escaped = text:gsub("[%z\1-\31\127]", function(char)
    return ({ ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" })[char]
      or string.format("\\x%02x", char:byte())
  end)
  return escaped
end

function M.git_root(filename)
  -- vim.fs.root() normalizes with environment expansion; filenames are literal here.
  local dir = filename ~= "" and vim.fs.dirname(filename) or nil
  while dir do
    if vim.uv.fs_stat(dir .. "/.git") then return dir end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end
end

return M
