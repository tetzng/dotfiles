local M = {}
local api, ts, uv = vim.api, vim.treesitter, vim.uv
local paths = require("config.paths")

local function notify(message)
  vim.notify(message, vim.log.levels.INFO)
end

local function parse(language)
  if not language then notify("Tree-sitter parser unavailable for this file"); return end
  local count = api.nvim_buf_line_count(0)
  if count > 5000 or api.nvim_buf_get_offset(0, count) > 512 * 1024 then
    notify("Document too large for navigation"); return
  end
  local ok, root = pcall(function()
    local parser = ts.get_parser(0, language)
    if parser then return parser:parse()[1]:root() end
  end)
  if ok and root then return root end
  notify("Tree-sitter parser unavailable for this file")
end

local function markdown()
  if vim.bo.filetype ~= "markdown" then notify("Not a Markdown buffer"); return end
  return parse("markdown")
end

local function jump(item)
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { item.row, item.col })
  vim.cmd("normal! zv")
end

local function pick(prompt, items, empty)
  if #items == 0 then notify(empty); return end
  local buf, win, tick = api.nvim_get_current_buf(), api.nvim_get_current_win(), api.nvim_buf_get_changedtick(0)
  vim.ui.select(items, {
    prompt = prompt,
    format_item = function(item)
      return ("%5d  %s %s"):format(item.row, item.kind, vim.fn.strcharpart(paths.display(item.name), 0, 160))
    end,
  }, function(item)
    if item and api.nvim_get_current_buf() == buf and api.nvim_get_current_win() == win
      and api.nvim_buf_get_changedtick(buf) == tick then jump(item) end
  end)
end

local function headings(root)
  local query = ts.query.parse("markdown", "[(atx_heading) (setext_heading)] @heading")
  local items = {}
  for _, node in query:iter_captures(root, 0) do
    local title = node:field("heading_content")[1]
    local marker = node:named_child(node:type() == "atx_heading" and 0 or 1)
    if title and marker then
      local row, col = node:start()
      local name = vim.trim(ts.get_node_text(title, 0)):gsub("%s+", " ")
      if node:type() == "atx_heading" then name = name:gsub(" #+$", "") end
      local level = tonumber(marker:type():match("h(%d)")) or 1
      items[#items + 1] = { row = row + 1, col = col, name = name, kind = string.rep("#", level) }
    end
  end
  return items
end

function M.headings()
  local root = markdown()
  if root then pick("Markdown headings", headings(root), "No Markdown headings") end
end

local function destination(root)
  local cursor = api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local inline = root:named_descendant_for_range(row, col, row, col)
  while inline and inline:type() ~= "inline" and inline:type() ~= "pipe_table_cell" do inline = inline:parent() end
  if not inline then return end
  local top, start = inline:start()
  if row == top then col = col - start end
  row = row - top
  local text = ts.get_node_text(inline, 0)
  local parser = ts.get_string_parser(text, "markdown_inline")
  local node = parser:parse()[1]:root():named_descendant_for_range(row, col, row, col)
  while node and node:type() ~= "inline_link" do node = node:parent() end
  if not node then return end
  for child in node:iter_children() do
    if child:type() == "link_destination" then return ts.get_node_text(child, text) end
  end
end

local function within(root, path)
  return path and (path == root or path:sub(1, #root + 1) == root .. "/")
end

local function local_file(relative)
  if relative:find("[%c\\]") or relative:match("^[/~]") or relative:match("^%a[%w+.-]*:") then return end
  local name = api.nvim_buf_get_name(0)
  if name == "" or vim.bo.buftype ~= "" then return end
  local dir, source = uv.fs_realpath(vim.fs.dirname(name)), uv.fs_realpath(name)
  if not dir or not source then return end
  local project, real_project = paths.git_root(name), paths.git_root(source)
  local entry = dir .. "/" .. vim.fs.basename(name)
  if entry ~= source and paths.git_root(entry) ~= real_project then return end
  local root = uv.fs_realpath(project or real_project or vim.fn.getcwd())
  if not root then return end
  if not project and not real_project and not within(root, dir) then root = dir end
  local function allowed(path)
    return within(root, path) and (not real_project or within(real_project, path))
  end
  if not allowed(dir) or not allowed(source) then return end
  local target = dir
  for part in relative:gmatch("[^/]+") do
    target = uv.fs_realpath(target .. "/" .. part)
    if not allowed(target) then return end
  end
  local stat = uv.fs_stat(target)
  if stat and stat.type == "file" then return target end
end

local function open(path)
  local buf = vim.fn.bufadd(path)
  if buf < 1 or uv.fs_realpath(api.nvim_buf_get_name(buf)) ~= path then return false end
  vim.fn.bufload(buf)
  if not api.nvim_buf_is_loaded(buf) then return false end
  vim.bo[buf].buflisted = true
  api.nvim_set_current_buf(buf)
  return true
end

function M.open_link()
  local root = markdown()
  if not root then return end
  local ok, href = pcall(destination, root)
  if not ok then notify("Markdown inline parser unavailable"); return end
  if not href then notify("No Markdown link under cursor"); return end
  if #href > 4096 then notify("Link too long"); return end
  href = href:gsub("^<(.*)>$", "%1"):gsub("\\(%p)", "%1")
  local path, fragment = href:match("^([^#]*)#?(.*)$")
  if path ~= "" then
    local target = local_file(vim.uri_decode(path))
    if not target then notify("Link does not resolve to a file in this project"); return end
    local success, opened = pcall(open, target)
    if not success or not opened then notify("Could not open linked file"); return end
  end
  if fragment == "" or vim.bo.filetype ~= "markdown" then return end
  local target = markdown()
  if not target then return end
  local decoded = vim.uri_decode(fragment)
  if decoded:find("%c") then notify("Invalid heading link"); return end
  local anchor = vim.fn.tolower(decoded)
  for _, item in ipairs(headings(target)) do
    local slug = vim.fn.tolower(item.name):gsub("[^%w%s_%-\128-\255]", ""):gsub("%s+", "-")
    if slug == anchor then jump(item); return end
  end
  notify("Markdown heading not found")
end

local declarations = {
  function_definition = "function", function_declaration = "function", function_item = "function",
  method_definition = "method", method_declaration = "method", method = "method",
  class_definition = "class", class_declaration = "class", class_specifier = "class", class = "class",
  struct_specifier = "struct",
}

local function symbol(node, language)
  local kind = declarations[node:type()]
  if not kind then return end
  local name = node:field("name")[1]
  if kind == "struct" and not node:field("body")[1] then return end
  if language == "c" and kind == "function" then
    name = node:field("declarator")[1]
    while name and name:field("declarator")[1] do name = name:field("declarator")[1] end
  elseif language == "lua" then
    if not name then
      local parent = node:parent()
      if parent:type() == "field" then name = parent:field("name")[1]
      elseif parent:type() == "expression_list" and parent:named_child_count() == 1 then
        local assignment = parent:parent()
        if assignment:type() == "assignment_statement" then
          local vars = assignment:named_child(0)
          if vars and vars:named_child_count() == 1 then name = vars:named_child(0) end
        end
      end
    end
    if name and name:type() == "method_index_expression" then kind = "method" end
  end
  if not name then return end
  local row, col = name:start()
  return { row = row + 1, col = col, kind = kind, name = ts.get_node_text(name, 0) }
end

function M.scope()
  local language = ts.language.get_lang(vim.bo.filetype)
  local root = parse(language)
  if not root then return end
  local cursor = api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local node = root:named_descendant_for_range(row, col, row, col)
  local names, current = {}, nil
  while node and #names < 8 do
    local item = symbol(node, language)
    if item then
      current = current or item
      table.insert(names, 1, vim.fn.strcharpart(item.name, 0, 80))
    end
    node = node:parent()
  end
  return names, current
end

function M.symbols()
  local language = ts.language.get_lang(vim.bo.filetype)
  local root = parse(language)
  if not root then return end
  local query = ts.query.parse(language, "(_) @node")
  local items, start = {}, uv.hrtime()
  for _, node in query:iter_captures(root, 0) do
    if uv.hrtime() - start > 100e6 then notify("Symbol lookup timed out"); return end
    local item = symbol(node, language)
    if item then items[#items + 1] = item end
  end
  pick("Buffer symbols", items, "No symbols in this buffer")
end

return M
