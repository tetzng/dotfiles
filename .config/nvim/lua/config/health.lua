local M = {}

---@return {name: string, level: string, message: string}[]
function M.inspect()
  local result = {}
  local function add(name, level, message)
    result[#result + 1] = { name = name, level = level, message = message }
  end
  local state = require("config.info").snapshot()
  local git_enabled = state.git.enabled or state.blame.enabled or state.explorer.git and state.explorer.git.enabled
  for _, name in ipairs({ "git", "rg", "fzf", "bat" }) do
    local path = vim.fn.exepath(name)
    if path ~= "" then add(name, "ok", name .. ": " .. path)
    elseif name == "bat" then add(name, "info", "bat not found; previews use plain text with line numbers.")
    elseif name == "git" then add(name, git_enabled and "warn" or "info", "git not found; Git decorations are unavailable.")
    else add(name, "error", name .. " not found; required for search.") end
  end
  for _, language in ipairs({ "markdown", "markdown_inline" }) do
    local ok, value = pcall(vim.treesitter.language.add, language)
    local available = ok and value ~= false
    add(language, available and "ok" or state.markdown.enabled and "warn" or "info",
      language .. (available and ": bundled parser is available" or ": parser is unavailable; Markdown decoration cannot render")
        .. (state.markdown.enabled and "" or " (disabled by settings)"))
  end
  local ok, ui = pcall(require, "vim._core.ui2")
  local ui_available = ok and type(ui.enable) == "function"
  add("ui2", ui_available and "ok" or state.ui.options and state.ui.options.enabled and "warn" or "info",
    ui_available and "Bundled UI2 is available (experimental); runtime " .. (state.ui.enabled and "on" or "off")
      or "Bundled UI2 is unavailable; native command input remains available")
  local error = require("config.preferences").error()
  add("settings", error and "warn" or "ok", error and (error .. "; using defaults") or "Reader settings are valid; :ReaderInfo shows effective states")
  return result
end

function M.check()
  vim.health.start("Custom reader configuration")
  for _, item in ipairs(M.inspect()) do vim.health[item.level](item.message) end
  vim.health.info("Edit lua/config/settings.lua and restart to change initial preferences. Runtime toggles are not persisted.")
end

return M
