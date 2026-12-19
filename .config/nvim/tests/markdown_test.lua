local failures, passed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1; print("ok - " .. name)
  else failures = failures + 1; io.stderr:write("FAIL - " .. name .. ": " .. tostring(err) .. "\n") end
end

local ok, markdown = pcall(require, "config.markdown")
if not ok then
  io.stderr:write("FAIL - Markdown decorations are unavailable\n")
  vim.cmd("cquit 1")
end
markdown.setup()
local api = vim.api
local root = vim.env.NVIM_CONFIG_TEST_DIR
local source = {
  "", "# 日本語 heading", "", "```lua", "local value = 1", "```", "",
  "- item", "- [x] done", "- [ ] pending", "> quote", "",
  "| Name | 数 |", "| :--- | ---: |", "| 日本語 | 1 |", "| A | 22222 |", "",
  "前文 [日本語](https://example.test/path) after", "", "plain",
}
local path = root .. "/reader 日本語.md"
vim.fn.writefile(source, path)
api.nvim_cmd({ cmd = "edit", args = { path } }, {})
local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
vim.wo.wrap = true
local function namespace(window)
  return api.nvim_get_namespaces()["reader-markdown:" .. (window or win)]
end
local function marks(window)
  local ns = namespace(window)
  return ns and api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true }) or {}
end
local function wait_for(fn, message)
  assert(vim.wait(2000, fn, 10), message)
end
local function has(row, predicate, window)
  for _, mark in ipairs(marks(window)) do
    if mark[2] == row and predicate(mark[4], mark[3]) then return true end
  end
  return false
end
local function group(row, wanted, window)
  return has(row, function(detail) return detail.hl_group == wanted or detail.line_hl_group == wanted end, window)
end
wait_for(function() return #marks() > 0 end, "Markdown buffer was not decorated")

test("first attached UI frame displays decorations without another user action", function()
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "-n", "-i", "NONE" }, { rpc = true })
  assert(child > 0)
  local function request(method, ...) return vim.rpcrequest(child, method, ...) end
  local success, err = pcall(function()
    request("nvim_ui_attach", 100, 35, { rgb = true })
    wait_for(function() return request("nvim_exec_lua", "return vim.v.vim_did_enter == 1", {}) end, "child startup missing")
    request("nvim_exec_lua", [[
      require("config.markdown").setup()
      vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
      vim.bo.filetype = "markdown"
      vim.wo.wrap = true
    ]], { source })
    wait_for(function() return request("nvim_exec_lua", [[
      local ns = vim.api.nvim_get_namespaces()["reader-markdown:" .. vim.api.nvim_get_current_win()]
      return ns ~= nil and #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) > 0
    ]], {}) end, "attached buffer not decorated")
    local grid = request("nvim_exec_lua", [[
      vim.cmd.redraw()
      local rows = {}
      for row = 1, vim.o.lines do
        local cells = {}
        for col = 1, vim.o.columns do cells[#cells + 1] = vim.fn.screenstring(row, col) end
        rows[#rows + 1] = table.concat(cells)
      end
      return table.concat(rows, "\n")
    ]], {})
    assert(grid:find("☑", 1, true) and grid:find("☐", 1, true) and grid:find("│", 1, true),
      "first actual grid still shows raw Markdown: " .. grid)
  end)
  pcall(vim.rpcnotify, child, "nvim_command", "qa!")
  if vim.fn.jobwait({ child }, 1000)[1] == -1 then vim.fn.jobstop(child) end
  assert(success, err)
end)

test("headings and code use real buffer decorations without touching source", function()
  assert(group(1, "ReaderMarkdownH1"), "heading highlight missing")
  assert(group(4, "ReaderMarkdownCode"), "code background missing")
  assert(markdown.status().last_ms >= 0)
  assert(vim.b[buf].reader_markdown.enabled and not vim.b[buf].reader_markdown.reason, "healthy document reports a disabled reason")
  assert(vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), source))
  assert(not vim.bo[buf].modified)
end)

test("lists tasks quotes and links render through extmarks at UTF-8 byte columns", function()
  assert(has(7, function(d) return d.conceal == "•" end), "list bullet missing")
  assert(has(8, function(d) return d.conceal == "☑" end), "checked task missing")
  assert(has(9, function(d) return d.conceal == "☐" end), "unchecked task missing")
  assert(has(10, function(d) return d.conceal == "▎" end), "quote border missing")
  assert(group(17, "ReaderMarkdownLink"), "link label missing")
  assert(has(17, function(d, col) return col == 7 and d.conceal == "" end), "Unicode link byte offset incorrect")
end)

test("Unicode table columns gain display-width padding and borders", function()
  assert(has(12, function(d) return d.conceal == "│" end), "table border missing")
  assert(has(13, function(d) return d.virt_text and d.virt_text[1][1]:find("─", 1, true) end), "delimiter rule missing")
  assert(has(13, function(d, col) return col == 1 and d.end_col == 7 and d.conceal == "" end),
    "delimiter whitespace would shift its right border")
  assert(has(13, function(d) return d.virt_text and d.virt_text[1][1] == "────────" end), "delimiter width differs from Japanese body cell")
  assert(has(15, function(d) return d.virt_text_pos == "inline" and d.virt_text[1][1] == "     " end),
    "Japanese cell width was counted as bytes instead of screen cells")
end)

test("cursor line is raw in each split without hiding decorations in another window", function()
  api.nvim_win_set_cursor(win, { 2, 0 })
  api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  wait_for(function() return not group(1, "ReaderMarkdownH1") end, "cursor heading still decorated")
  vim.cmd("vsplit")
  local other = api.nvim_get_current_win()
  api.nvim_win_set_cursor(other, { 20, 0 })
  api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  wait_for(function() return group(1, "ReaderMarkdownH1", other) end, "second window heading missing")
  assert(not group(1, "ReaderMarkdownH1", win), "split cursor state leaked")
  assert(vim.deep_equal(api.nvim__ns_get(namespace(other)).wins, { other }), "decorations are not window-scoped")
  vim.cmd.close()
end)

test("yank and explicit save preserve literal Markdown", function()
  vim.opt.clipboard = ""
  api.nvim_win_set_cursor(win, { 1, 0 })
  vim.cmd('normal! gg"zyG')
  assert(vim.fn.getreg("z") == table.concat(source, "\n") .. "\n", "clipboard text was decorated")
  vim.cmd.write()
  assert(vim.deep_equal(vim.fn.readfile(path), source), "saved content was decorated")
end)

test("edits clear old decorations and rebuild from the latest parse", function()
  api.nvim_buf_set_lines(buf, 1, 2, false, { "plain replacement" })
  api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  wait_for(function() return not group(1, "ReaderMarkdownH1") end, "stale heading after edit")
  api.nvim_buf_set_lines(buf, 1, 2, false, { "## New heading" })
  api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  wait_for(function() return group(1, "ReaderMarkdownH2") end, "new heading missing")
end)

test("toggle restores owned options and wrap remains under user control", function()
  assert(vim.wo.wrap and vim.wo.conceallevel == 2 and vim.wo.concealcursor == "")
  vim.cmd.MarkdownToggle()
  assert(#marks() == 0 and vim.wo.conceallevel == 0, "toggle did not restore conceallevel")
  assert(vim.wo.wrap, "toggle changed wrap")
  vim.cmd.MarkdownToggle()
  wait_for(function() return #marks() > 0 end, "toggle did not restore decorations")
  assert(vim.b[buf].reader_markdown.enabled and not vim.b[buf].reader_markdown.reason,
    "toggle restored decoration but left a disabled status")
  vim.wo.conceallevel = 1
  vim.cmd.enew()
  assert(vim.wo.conceallevel == 1, "leaving Markdown erased a newer user option")
end)

test("background changes recolor headings and code for dark and light palettes", function()
  vim.o.background = "dark"
  vim.api.nvim_exec_autocmds("ColorScheme", {})
  local dark = api.nvim_get_hl(0, { name = "ReaderMarkdownCode", link = false }).bg
  vim.o.background = "light"
  vim.api.nvim_exec_autocmds("ColorScheme", {})
  local light = api.nvim_get_hl(0, { name = "ReaderMarkdownCode", link = false }).bg
  assert(dark and light and dark ~= light, "code background did not adapt")
  assert(api.nvim_get_hl(0, { name = "ReaderMarkdownH1", link = false }).fg)
end)

test("links inside tables retain literal widths for Unicode column alignment", function()
  vim.cmd.enew()
  buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  api.nvim_buf_set_lines(buf, 0, -1, false, { "", "| Link | 値 |", "| --- | --- |", "| [日本語](https://example.test) | 1 |", "", "plain" })
  vim.bo.filetype = "markdown"
  wait_for(function() return #marks() > 0 end, "table not decorated")
  assert(not has(3, function(d) return d.conceal == "" end), "hidden inline link changed the aligned table cell width")
  assert(group(3, "ReaderMarkdownLink"), "table link lost its emphasis")
end)

test("changing filetype restores conceal options and removes Markdown decoration", function()
  assert(vim.wo.conceallevel == 2)
  vim.bo.filetype = "text"
  assert(#marks() == 0 and vim.wo.conceallevel == 1, "Markdown state remained after changing filetype")
end)

test("scrolling and rapid edits decorate only the viewport from the latest document", function()
  vim.cmd.enew()
  buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local lines = {}
  for i = 1, 2000 do lines[i] = "# Heading " .. i end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo.filetype = "markdown"
  api.nvim_win_set_cursor(win, { 1498, 0 })
  vim.cmd("normal! zt")
  vim.defer_fn(function() api.nvim_buf_set_lines(buf, 1499, 1500, false, { "## Intermediate" }) end, 36)
  vim.defer_fn(function() api.nvim_buf_set_lines(buf, 1499, 1500, false, { "### Latest 日本語" }) end, 39)
  api.nvim_exec_autocmds("WinScrolled", {})
  wait_for(function() return group(1499, "ReaderMarkdownH3") end, "scrolled heading did not reflect latest edit")
  assert(not group(1499, "ReaderMarkdownH1") and not group(1499, "ReaderMarkdownH2"), "stale parse won over latest edit")
  assert(#marks() < 1000 and not group(1, "ReaderMarkdownH1"), "entire document was rendered instead of visible rows")
end)

test("very wide tables cannot monopolize the editor before the decoration budget check", function()
  local wide = api.nvim_create_buf(true, false)
  api.nvim_set_current_buf(wide)
  local row = "|" .. string.rep(" a |", 10000)
  local delimiter = "|" .. string.rep(" - |", 10000)
  api.nvim_buf_set_lines(wide, 0, -1, false, { "intro", row, delimiter, row })
  local started = vim.uv.hrtime()
  vim.bo[wide].filetype = "markdown"
  wait_for(function() return vim.b[wide].reader_markdown ~= nil end, "wide table did not settle")
  assert(vim.uv.hrtime() - started < 1500e6, "wide table blocked the editor for more than 1.5 seconds")
  assert(api.nvim_buf_get_lines(wide, 1, 2, false)[1] == row, "budget handling changed the table")
  api.nvim_set_current_buf(buf)
  api.nvim_buf_delete(wide, { force = true })
end)

test("large documents disable decoration with an explicit reason", function()
  vim.cmd.enew()
  buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local large = {}
  for i = 1, 12000 do large[i] = "# Heading " .. i end
  api.nvim_buf_set_lines(buf, 0, -1, false, large)
  local start = vim.uv.hrtime()
  vim.bo.filetype = "markdown"
  wait_for(function() return vim.b[buf].reader_markdown and vim.b[buf].reader_markdown.reason end, "size limit reason missing")
  assert(#marks() == 0 and (vim.uv.hrtime() - start) / 1e6 < 1000, "large buffer processing was not bounded")
end)

test("one oversized line is bounded before parsing and recovers after shrinking", function()
  api.nvim_buf_set_lines(buf, 0, -1, false, { "# " .. string.rep("x", 600 * 1024) })
  wait_for(function() return vim.b[buf].reader_markdown.reason == "Document exceeds 512 KiB" end, "byte limit missing")
  assert(#marks() == 0)
  api.nvim_buf_set_lines(buf, 0, -1, false, { "", "# Small again" })
  api.nvim_win_set_cursor(win, { 1, 0 })
  wait_for(function() return group(1, "ReaderMarkdownH1") end, "shrinking document did not restore rendering")
  assert(vim.b[buf].reader_markdown.enabled and not vim.b[buf].reader_markdown.reason)
end)

if failures > 0 then
  io.stderr:write(failures .. " Markdown tests failed\n")
  vim.cmd("cquit 1")
end
print(passed .. " Markdown tests passed")
vim.cmd("qa!")
