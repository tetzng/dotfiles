-- Paths from the filesystem are literal data, not shell or Ex expressions.
local M = {}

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
