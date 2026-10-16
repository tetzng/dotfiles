local M = {}
local api = vim.api
local buffers, windows = {}, {}
local initialized = false
---@type ReaderFeatureOptions
local options = require("config.preferences").initial("markdown")
local max_lines, max_bytes, max_marks = 5000, 512 * 1024, 20000
local refresh, request

local function colors()
  local light = vim.o.background == "light"
  local palette = require("config.theme").palette()
  local fg = { palette.red, palette.yellow, palette.green, palette.teal, palette.blue, palette.mauve }
  for i, color in ipairs(fg) do
    api.nvim_set_hl(0, "ReaderMarkdownH" .. i, { fg = color, bold = true })
  end
  api.nvim_set_hl(0, "ReaderMarkdownCode", { bg = palette.mantle })
  api.nvim_set_hl(0, "ReaderMarkdownBullet", { fg = fg[6] })
  api.nvim_set_hl(0, "ReaderMarkdownChecked", { fg = fg[3] })
  api.nvim_set_hl(0, "ReaderMarkdownQuote", { fg = palette.subtext0, italic = true })
  api.nvim_set_hl(0, "ReaderMarkdownTable", { fg = light and palette.overlay0 or palette.surface2 })
  api.nvim_set_hl(0, "ReaderMarkdownLink", { fg = fg[5], underline = true })
end

local function clear_window(win, restore)
  local state = windows[win]
  if not state then return end
  if api.nvim_buf_is_valid(state.buf) then api.nvim_buf_clear_namespace(state.buf, state.ns, 0, -1) end
  if restore and api.nvim_win_is_valid(win) then
    -- Do not undo option changes made by the user while rendering was active.
    if vim.wo[win].conceallevel == 2 then vim.wo[win].conceallevel = state.original.conceallevel end
    if vim.wo[win].concealcursor == "" then vim.wo[win].concealcursor = state.original.concealcursor end
  end
  windows[win] = nil
end

local function clear_buffer(buf)
  for _, state in pairs(windows) do
    if state.buf == buf and api.nvim_buf_is_valid(buf) then api.nvim_buf_clear_namespace(buf, state.ns, 0, -1) end
  end
end

local function status(buf, enabled, reason)
  if api.nvim_buf_is_valid(buf) then vim.b[buf].reader_markdown = { enabled = enabled, reason = reason } end
end

local function enabled_for(buf)
  local disabled = vim.b[buf].reader_markdown_disabled
  if disabled ~= nil then return not disabled end
  return options.enabled
end

local function eligible(buf)
  return api.nvim_buf_is_valid(buf) and api.nvim_buf_is_loaded(buf)
    and vim.bo[buf].filetype == "markdown" and vim.bo[buf].buftype == ""
    and enabled_for(buf)
end

local function render(win, buf, state)
  if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then return end
  if not state.records then clear_window(win, true); return end
  local window = windows[win]
  if window and window.buf ~= buf then clear_window(win, true); window = nil end
  if not window then
    local original = { conceallevel = vim.wo[win].conceallevel, concealcursor = vim.wo[win].concealcursor }
    -- A split inherits the renderer's options. Inherit its saved originals too.
    for _, existing in pairs(windows) do
      if existing.buf == buf and original.conceallevel == 2 and original.concealcursor == "" then
        original = vim.deepcopy(existing.original)
        break
      end
    end
    window = { buf = buf, original = original, ns = api.nvim_create_namespace("reader-markdown:" .. win) }
    windows[win] = window
    -- Neovim 0.12's window-scoped namespaces keep each split's cursor row raw.
    api.nvim__ns_set(window.ns, { wins = { win } })
    vim.wo[win].conceallevel = 2
    vim.wo[win].concealcursor = ""
  end
  api.nvim_buf_clear_namespace(buf, window.ns, 0, -1)
  local view = api.nvim_win_call(win, function() return { vim.fn.line("w0") - 1, vim.fn.line("w$") } end)
  local first, last = math.max(0, view[1] - 20), math.min(api.nvim_buf_line_count(buf), view[2] + 20)
  local cursor = api.nvim_win_get_cursor(win)[1] - 1
  for row = first, last - 1 do
    if row ~= cursor then
      for _, mark in ipairs(state.records[row] or {}) do
        api.nvim_buf_set_extmark(buf, window.ns, row, mark.col, mark.opts)
      end
    end
  end
end

local function build(buf, parser)
  local records, count, steps, virtual_bytes, tables, table_rows = {}, 0, 0, 0, {}, {}
  local started = vim.uv.hrtime()
  local function budget()
    steps = steps + 1
    if steps % 64 == 0 and vim.uv.hrtime() - started > 30e6 then error("Decoration budget exceeded") end
  end
  local function repeated(text, count)
    virtual_bytes = virtual_bytes + #text * count
    if virtual_bytes > max_bytes then error("Decoration budget exceeded") end
    return string.rep(text, count)
  end
  local function add(row, col, opts)
    budget()
    count = count + 1
    if count > max_marks or (count % 128 == 0 and vim.uv.hrtime() - started > 30e6) then
      error("Decoration budget exceeded")
    end
    opts.priority = opts.priority or 120
    opts.strict = false
    records[row] = records[row] or {}
    records[row][#records[row] + 1] = { col = col, opts = opts }
  end
  local function span(node, group, conceal)
    local row, col, last, finish = node:range()
    -- Split multiline ranges so the cursor row can remain completely raw.
    for line = row, last do
      local start = line == row and col or 0
      local ending = line == last and finish or #api.nvim_buf_get_lines(buf, line, line + 1, false)[1]
      if ending > start then add(line, start, { end_col = ending, hl_group = group, conceal = conceal }) end
    end
  end
  local function lines(node, group)
    local first, _, last, finish = node:range()
    if finish == 0 then last = last - 1 end
    for row = first, last do add(row, 0, { line_hl_group = group }) end
  end
  local function table_parent(node)
    local parent = node
    while parent do
      if parent:type() == "pipe_table" then return parent end
      parent = parent:parent()
    end
  end
  local trees = { markdown = {}, markdown_inline = {} }
  parser:for_each_tree(function(tree, language)
    if trees[language:lang()] then table.insert(trees[language:lang()], tree) end
  end)
  -- Block captures establish table ranges before injected inline trees are read.
  for _, language in ipairs({ "markdown", "markdown_inline" }) do
    local query = vim.treesitter.query.get(language, "highlights")
    for _, tree in ipairs(trees[language]) do
      for id, node, metadata in query:iter_captures(tree:root(), buf) do
        budget()
        local capture, kind = query.captures[id], node:type()
        local level = capture:match("^markup%.heading%.(%d)$")
        if level then
          lines(node, "ReaderMarkdownH" .. level)
          if kind == "atx_heading" then
            local marker = node:named_child(0)
            if marker then span(marker, "ReaderMarkdownH" .. level, "") end
          elseif kind:match("^setext_h%d_underline$") then span(node, "ReaderMarkdownTable", "─") end
        elseif capture == "markup.raw.block" then
          if kind == "fenced_code_block" or kind == "indented_code_block" then lines(node, "ReaderMarkdownCode")
          elseif kind == "fenced_code_block_delimiter" then span(node, "ReaderMarkdownTable", "─") end
        elseif capture == "markup.list" then
          local row, col = node:range()
          if kind == "list_marker_minus" or kind == "list_marker_plus" or kind == "list_marker_star" then
            add(row, col, { end_col = col + 1, conceal = "•", hl_group = "ReaderMarkdownBullet" })
          else span(node, "ReaderMarkdownBullet") end
        elseif capture == "markup.list.checked" then span(node, "ReaderMarkdownChecked", "☑")
        elseif capture == "markup.list.unchecked" then span(node, "ReaderMarkdownBullet", "☐")
        elseif capture == "markup.quote" then span(node, "ReaderMarkdownQuote")
        elseif capture == "punctuation.special" then
          local parent = table_parent(node)
          if parent then
            local row, _, last = parent:range()
            tables[row] = parent
            for table_row = row, last do table_rows[table_row] = true end
          elseif kind == "block_quote_marker" or kind == "block_continuation" then
            local row, col = node:range()
            local text = vim.treesitter.get_node_text(node, buf)
            for offset = 1, #text do
              budget()
              if text:sub(offset, offset) == ">" then
                add(row, col + offset - 1, { end_col = col + offset, conceal = "▎", hl_group = "ReaderMarkdownQuote" })
              end
            end
          end
        elseif capture == "markup.link.label" or capture == "markup.link.url" then
          span(node, "ReaderMarkdownLink")
        elseif capture == "markup.link" and metadata.conceal == "" then
          -- Keep table cells literal so display-width alignment stays predictable.
          local row = node:range()
          if not table_rows[row] then span(node, "ReaderMarkdownLink", "") end
        end
      end
    end
  end
  for _, node in pairs(tables) do
    local rows, widths, align = {}, {}, {}
    for row_node in node:iter_children() do
      budget()
      local kind = row_node:type()
      if kind == "pipe_table_header" or kind == "pipe_table_row" or kind == "pipe_table_delimiter_row" then
        local cells, pipes = {}, {}
        for child in row_node:iter_children() do
          budget()
          if child:type() == "pipe_table_cell" or child:type() == "pipe_table_delimiter_cell" then
            cells[#cells + 1] = { node = child }
          elseif child:type() == "|" then pipes[#pipes + 1] = child end
        end
        -- Cell nodes omit leading spaces, and delimiter nodes omit trailing
        -- spaces too. Measure the complete source field between the pipes.
        local pipe_index = 1
        for _, cell in ipairs(cells) do
          budget()
          local row, col, _, finish = cell.node:range()
          local _, row_start, _, row_end = row_node:range()
          local first, last = row_start, row_end
          -- Cell/pipe positions are ordered. Never rescan every pipe for each
          -- cell: an otherwise small but wide table would become quadratic.
          while pipes[pipe_index] do
            local pipe = pipes[pipe_index]
            local _, pipe_col, _, pipe_end = pipe:range()
            if pipe_end <= col then first = pipe_end; pipe_index = pipe_index + 1
            elseif pipe_col >= finish then last = pipe_col; break end
            if pipe_end > col and pipe_col < finish then pipe_index = pipe_index + 1 end
          end
          cell.row, cell.first, cell.last = row, first, last
          cell.text = api.nvim_buf_get_text(buf, row, first, row, last, {})[1]
          cell.width = vim.fn.strdisplaywidth(cell.text)
        end
        rows[#rows + 1] = { cells = cells, pipes = pipes, delimiter = kind == "pipe_table_delimiter_row" }
        for i, cell in ipairs(cells) do
          if kind == "pipe_table_delimiter_row" then
            local text = vim.trim(cell.text)
            align[i] = text:sub(-1) == ":" and (text:sub(1, 1) == ":" and "center" or "right") or "left"
          else widths[i] = math.max(widths[i] or 0, cell.width) end
        end
      end
    end
    for _, row in ipairs(rows) do
      for _, pipe in ipairs(row.pipes) do span(pipe, "ReaderMarkdownTable", "│") end
      for i, cell in ipairs(row.cells) do
        budget()
        local sr, sc, ec = cell.row, cell.first, cell.last
        local width = widths[i] or cell.width
        if row.delimiter then
          add(sr, sc, { end_col = ec, conceal = "", hl_group = "ReaderMarkdownTable" })
          add(sr, sc, { virt_text = { { repeated("─", width), "ReaderMarkdownTable" } }, virt_text_pos = "inline" })
        else
          local padding = math.max(0, width - cell.width)
          local before = align[i] == "right" and padding or align[i] == "center" and math.floor(padding / 2) or 0
          local after = padding - before
          if before > 0 then add(sr, sc, { virt_text = { { repeated(" ", before) } }, virt_text_pos = "inline" }) end
          if after > 0 then add(sr, ec, { virt_text = { { repeated(" ", after) } }, virt_text_pos = "inline" }) end
        end
      end
    end
  end
  return records
end

refresh = function()
  for win in pairs(windows) do
    if not api.nvim_win_is_valid(win) or not eligible(api.nvim_win_get_buf(win)) then clear_window(win, true) end
  end
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if eligible(buf) then
      local state = buffers[buf]
      if state and state.tick == api.nvim_buf_get_changedtick(buf) then render(win, buf, state)
      else request(buf) end
    end
  end
end

request = function(buf)
  if not eligible(buf) then clear_buffer(buf); return end
  local state = buffers[buf]
  if not state then
    state = {}
    buffers[buf] = state
    api.nvim_buf_attach(buf, false, {
      on_lines = function()
        state.records, state.tick = nil, nil
        clear_buffer(buf)
        vim.schedule(function() request(buf) end)
      end,
      on_detach = function() buffers[buf] = nil end,
    })
  end
  if state.pending then return end
  state.pending = true
  vim.defer_fn(function()
    state.pending = false
    if not eligible(buf) or buffers[buf] ~= state then return end
    local tick = api.nvim_buf_get_changedtick(buf)
    local reason
    if api.nvim_buf_line_count(buf) > max_lines then reason = "Document exceeds 5,000 lines"
    elseif api.nvim_buf_get_offset(buf, api.nvim_buf_line_count(buf)) > max_bytes then reason = "Document exceeds 512 KiB" end
    if reason then
      state.records, state.tick = nil, tick
      status(buf, false, reason)
      refresh()
      return
    end
    local available, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
    if not available or not vim.treesitter.language.add("markdown_inline") then
      status(buf, false, "Bundled Markdown parsers are unavailable")
      state.tick = tick
      return
    end
    parser:parse(true, function(err)
      vim.schedule(function()
        if not eligible(buf) or buffers[buf] ~= state or tick ~= api.nvim_buf_get_changedtick(buf) then return end
        local success, records = false, nil
        if not err then success, records = pcall(build, buf, parser) end
        state.records, state.tick = success and records or nil, tick
        local reason
        if not success then reason = err and "Markdown parsing timed out" or "Decoration budget exceeded" end
        status(buf, success, reason)
        refresh()
      end)
    end)
  end, 35)
end

function M.status()
  local buf = api.nvim_get_current_buf()
  local active = enabled_for(buf)
  local state = vim.b[buf].reader_markdown or {}
  return { enabled = options.enabled, options = vim.deepcopy(options), buffer_enabled = active,
    reason = vim.bo[buf].filetype ~= "markdown" and "Not a Markdown buffer"
      or not active and "Disabled in this buffer" or state.reason,
    rendered = active and state.enabled == true }
end

---@param opts? ReaderFeatureOptions
function M.setup(opts)
  if initialized and opts == nil then return end
  options = require("config.preferences").resolve("markdown", opts == nil and options or opts)
  colors()
  if initialized then refresh(); return end
  initialized = true
  local group = api.nvim_create_augroup("ReaderMarkdown", { clear = true })
  api.nvim_create_autocmd({ "FileType", "BufWinEnter", "WinEnter", "CursorMoved", "CursorMovedI", "WinScrolled", "TextChanged", "TextChangedI" }, {
    group = group,
    callback = refresh,
  })
  api.nvim_create_autocmd("WinClosed", { group = group, callback = function(args) clear_window(tonumber(args.match), false) end })
  api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(args) buffers[args.buf] = nil end })
  api.nvim_create_autocmd({ "ColorScheme", "OptionSet" }, {
    group = group,
    callback = function(args) if args.event == "ColorScheme" or args.match == "background" then colors() end end,
  })
  api.nvim_create_user_command("MarkdownToggle", function()
    local buf = api.nvim_get_current_buf()
    if vim.bo[buf].filetype ~= "markdown" then vim.notify("MarkdownToggle requires a Markdown buffer", vim.log.levels.INFO); return end
    vim.b[buf].reader_markdown_disabled = enabled_for(buf)
    if vim.b[buf].reader_markdown_disabled then
      status(buf, false, "Disabled with MarkdownToggle")
      for win, state in pairs(windows) do if state.buf == buf then clear_window(win, true) end end
    else
      local state = buffers[buf]
      if state and state.records and state.tick == api.nvim_buf_get_changedtick(buf) then status(buf, true)
      elseif state then state.tick = nil end
      refresh()
    end
  end, { desc = "Toggle Markdown decoration in this buffer" })
  refresh()
end

return M
