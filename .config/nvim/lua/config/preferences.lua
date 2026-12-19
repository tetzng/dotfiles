local M = {}
local last_error, initial
local boolean = { kind = "boolean" }
local function integer(min, max) return { kind = "number", min = min, max = max } end
local color_fields = {}
for _, name in ipairs({ "rosewater", "flamingo", "pink", "mauve", "red", "maroon", "peach", "yellow", "green",
  "teal", "sky", "sapphire", "blue", "lavender", "text", "subtext1", "subtext0", "overlay2", "overlay1",
  "overlay0", "surface2", "surface1", "surface0", "base", "mantle", "crust" }) do
  color_fields[name] = { kind = "string", color = true }
end
local schemas = {
  explorer = { icons = boolean, show_hidden = boolean, width = integer(20, 120),
    follow = { fields = { enabled = boolean, auto_expand = boolean, auto_collapse = boolean,
      highlight_current = boolean, change_root = boolean } },
    git = { fields = { enabled = boolean, show_ignored = boolean, poll_interval_ms = integer(500, 60000) } } },
  git = { enabled = boolean, poll_interval_ms = integer(500, 60000) },
  blame = { enabled = boolean, delay_ms = integer(100, 5000) },
  markdown = { enabled = boolean }, ui = { enabled = boolean }, statusline = { enabled = boolean },
  colors = { dark = { fields = color_fields }, light = { fields = color_fields } },
}
local defaults = {
  explorer = { icons = true, show_hidden = true, width = 34,
    follow = { enabled = true, auto_expand = true, auto_collapse = false,
      highlight_current = true, change_root = true },
    git = { enabled = true, show_ignored = true, poll_interval_ms = 3000 } },
  git = { enabled = true, poll_interval_ms = 2500 },
  blame = { enabled = true, delay_ms = 400 },
  markdown = { enabled = true }, ui = { enabled = true }, statusline = { enabled = true },
  colors = { dark = {}, light = {} },
}
local root_schema = {}
for name, fields in pairs(schemas) do root_schema[name] = { fields = fields } end

local function invalid(path, expected)
  error("Invalid setting " .. path .. ": expected " .. expected, 0)
end

local function merge(input, base, schema, path)
  if input == nil then input = {} end
  if type(input) ~= "table" then invalid(path, "a table") end
  local result = vim.deepcopy(base)
  for key, value in pairs(input) do
    local name = path .. "." .. tostring(key)
    local rule = schema[key]
    if not rule then error("Unknown setting " .. name, 0) end
    if rule.fields then
      result[key] = merge(value, base[key] or {}, rule.fields, name)
    else
      if type(value) ~= rule.kind then invalid(name, rule.kind) end
      if rule.kind == "number" and (value ~= value or value % 1 ~= 0 or value < rule.min or value > rule.max) then
        invalid(name, ("an integer from %d to %d"):format(rule.min, rule.max))
      end
      if rule.color and not value:match("^#%x%x%x%x%x%x$") then invalid(name, "a color such as #89b4fa") end
      result[key] = value
    end
  end
  return result
end

---@param section string
---@param opts? table
---@return table
function M.resolve(section, opts)
  if not schemas[section] then error("Unknown configuration section " .. tostring(section), 0) end
  return merge(opts, defaults[section], schemas[section], section)
end

---@param opts? ReaderSettings
---@return ReaderSettings
function M.validate(opts)
  return merge(opts, defaults, root_schema, "settings")
end

---@return ReaderSettings
function M.load()
  local ok, value = pcall(require, "config.settings")
  if ok then ok, value = pcall(M.validate, value) end
  last_error = not ok and tostring(value) or nil
  if last_error then
    local message = last_error .. ". Using default reader settings. See :checkhealth config."
    vim.schedule(function()
      vim.notify(message, vim.log.levels.WARN)
    end)
    initial = defaults
  else
    initial = value
  end
  return vim.deepcopy(initial)
end

---@param section string
---@return table
function M.initial(section)
  if not schemas[section] then error("Unknown configuration section " .. tostring(section), 0) end
  return vim.deepcopy((initial or defaults)[section])
end

---@return string?
function M.error() return last_error end

return M
