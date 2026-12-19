local api, uv = vim.api, vim.uv
local explorer = require('config.explorer')
local base = assert(uv.fs_realpath(vim.env.NVIM_CONFIG_TEST_DIR)) .. '/actions'
vim.fn.mkdir(base, 'p')
vim.o.columns, vim.o.lines = 120, 40
local passed, failed, serial, notices = 0, 0, 0, {}
vim.notify = function(text) notices[#notices + 1] = text end
local answer, selection
vim.ui.input = function(_, callback) callback(answer) end
vim.ui.select = function(items, _, callback)
  if selection then callback(items[selection], selection) else callback(nil) end
end
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local f = assert(io.open(path, 'wb')); f:write(text); f:close()
end
local function read(path)
  local f = assert(io.open(path, 'rb')); local text = f:read('*a'); f:close(); return text
end
local function key(value)
  api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false)
end
local function wait_for(fn, text) assert(vim.wait(3000, fn, 10), text) end
local function choose(view, path)
  local win = vim.fn.bufwinid(view.buf)
  assert(win > 0)
  local row
  wait_for(function()
    for i, entry in ipairs(view.rows) do if entry.path == path then row = i; return true end end
  end, 'missing row ' .. path)
  api.nvim_set_current_win(win); api.nvim_win_set_cursor(win, { row, 0 })
end
local function open(root) local view = assert(explorer.open({ cwd = root })); choose(view, root); return view end
local function test(name, fn)
  serial = serial + 1
  local root = base .. '/case-' .. serial
  vim.fn.mkdir(root, 'p'); vim.cmd.tabnew()
  answer, selection = nil, nil
  local ok, err = xpcall(function() fn(root) end, debug.traceback)
  if ok then passed = passed + 1; print('ok - ' .. name)
  else failed = failed + 1; io.stderr:write('FAIL - ' .. name .. ': ' .. err .. '\n') end
  while #api.nvim_list_tabpages() > 1 do vim.cmd('tabclose!') end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_valid(b) and api.nvim_buf_get_name(b):sub(1, #base) == base then api.nvim_buf_delete(b, { force = true }) end
  end
end

test('create mappings use the selected folder and preserve literal names', function(root)
  local view = open(root)
  answer = '日本語 $HOME %'; key('A')
  assert(uv.fs_stat(root .. '/' .. answer), 'directory not created')
  choose(view, root .. '/' .. answer)
  local folder = root .. '/' .. answer
  answer = "new 'file.txt"; key('a')
  local target = folder .. '/' .. answer
  assert(read(target) == '')
  choose(view, target)
  assert(api.nvim_get_current_line():find(answer, 1, true))
  answer = nil; key('a')
  assert(not uv.fs_stat(folder .. '/nil'))
end)

test('rename mapping retains unsaved buffer contents and refreshes both tabs', function(root)
  local src = root .. '/old.txt'; write(src, 'disk\n')
  local buf = vim.fn.bufadd(src); vim.fn.bufload(buf)
  api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved edits' })
  local first = open(root)
  vim.cmd.tabnew(); local second = open(root)
  choose(second, src); answer = 'new 日本語.txt'; key('r')
  assert(api.nvim_buf_get_name(buf) == root .. '/' .. answer)
  assert(vim.bo[buf].modified and read(root .. '/' .. answer) == 'disk\n')
  assert(api.nvim_buf_get_lines(buf, 0, -1, false)[1] == 'unsaved edits')
  local function found(view)
    for _, row in ipairs(view.rows) do if row.path == root .. '/' .. answer then return true end end
  end
  wait_for(function() return found(first) and found(second) end, 'views were not refreshed')
end)

test('copy clipboard works across trees and paste never overwrites', function(root)
  write(root .. '/source/item', 'copy contents\n'); vim.fn.mkdir(root .. '/destination', 'p')
  local view = open(root); choose(view, root .. '/source'); key('y')
  vim.cmd.tabnew(); view = open(root .. '/destination'); key('p')
  assert(read(root .. '/destination/source/item') == 'copy contents\n')
  write(root .. '/destination/source/item', 'keep replacement\n')
  choose(view, root .. '/destination'); key('p')
  assert(read(root .. '/destination/source/item') == 'keep replacement\n')
  assert(read(root .. '/source/item') == 'copy contents\n')
  key('c')
end)

test('cut retains source until a successful paste and then clears the clipboard', function(root)
  write(root .. '/source/file', 'move me\n'); write(root .. '/destination/file', 'collision\n')
  local view = open(root); choose(view, root .. '/source'); key('l')
  choose(view, root .. '/source/file'); key('x')
  assert(read(root .. '/source/file') == 'move me\n')
  choose(view, root .. '/destination'); key('p')
  assert(read(root .. '/source/file') == 'move me\n' and read(root .. '/destination/file') == 'collision\n')
  assert(uv.fs_unlink(root .. '/destination/file')); key('p')
  assert(not uv.fs_stat(root .. '/source/file') and read(root .. '/destination/file') == 'move me\n')
  choose(view, root); key('p')
  assert(not uv.fs_stat(root .. '/file'), 'cut clipboard remained after success')
end)

test('move prompt treats relative destinations as relative to the selected parent', function(root)
  write(root .. '/file', 'move\n'); vim.fn.mkdir(root .. '/destination', 'p')
  local view = open(root); choose(view, root .. '/file')
  answer = 'destination/moved.txt'; key('m')
  assert(read(root .. '/destination/moved.txt') == 'move\n' and not uv.fs_stat(root .. '/file'))
end)

test('trash requires confirmation and restore offers persistent recovery', function(root)
  local src = root .. '/delete.txt'; write(src, 'recover\n')
  local view = open(root); choose(view, src)
  selection = 1; key('d'); assert(read(src) == 'recover\n', 'cancel must be the default')
  selection = 2; key('d'); assert(not uv.fs_stat(src), 'confirmed item was not trashed')
  selection = 1; key('u'); assert(read(src) == 'recover\n')
end)

test('trash blocks unsaved descendants and forbids changing the explorer root', function(root)
  local src = root .. '/folder/file'; write(src, 'disk\n')
  local buf = vim.fn.bufadd(src); vim.fn.bufload(buf); api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved' })
  local view = open(root); choose(view, root .. '/folder'); selection = 2; key('d')
  assert(read(src) == 'disk\n' and vim.bo[buf].modified)
  choose(view, root); answer = 'renamed-root'; key('r'); key('d')
  assert(uv.fs_stat(root) and read(src) == 'disk\n')
end)

test('hidden state is visible and toggles without removing the root', function(root)
  write(root .. '/.secret', 'hidden\n')
  local view = open(root)
  assert(api.nvim_buf_get_lines(view.buf, 0, 1, false)[1]:find('hidden:on', 1, true))
  key('.')
  assert(api.nvim_buf_get_lines(view.buf, 0, 1, false)[1]:find('hidden:off', 1, true))
  for _, row in ipairs(view.rows) do assert(row.path ~= root .. '/.secret') end
  choose(view, root)
end)

test('rename through an alias updates other tree roots and the clipboard by file identity', function(root)
  write(root .. '/real/old/file', 'identity\n')
  assert(uv.fs_symlink(root .. '/real', root .. '/alias'))
  local first = open(root .. '/real/old')
  choose(first, root .. '/real/old/file'); key('y')
  vim.cmd.tabnew(); local second = open(root .. '/alias')
  choose(second, root .. '/alias/old'); answer = 'new'; key('r')
  assert(first.root == root .. '/real/new', 'other tree retained a removed alias')
  assert(vim.b[first.buf].explorer_root == first.root)
  wait_for(function()
    for _, row in ipairs(first.rows) do if row.path == root .. '/real/new/file' then return true end end
  end, 'renamed root did not refresh')
  choose(second, root .. '/alias'); key('p')
  assert(read(root .. '/real/file') == 'identity\n', 'clipboard retained the removed path')
  key('c')
end)

test('trashing through an alias moves a nested tree to its surviving parent', function(root)
  write(root .. '/real/old/file', 'trash alias\n')
  assert(uv.fs_symlink(root .. '/real', root .. '/alias'))
  local first = open(root .. '/real/old')
  vim.cmd.tabnew(); local second = open(root .. '/alias')
  choose(second, root .. '/alias/old'); selection = 2; key('d')
  assert(first.root == root .. '/real' and uv.fs_stat(first.root), 'nested tree was left inside trash')
end)

test('renaming a physical folder preserves the active path in an aliased tree', function(root)
  write(root .. '/real/old/nested/file', 'saved\n')
  assert(uv.fs_symlink(root .. '/real', root .. '/alias'))
  local buf = vim.fn.bufadd(root .. '/real/old/nested/file'); vim.fn.bufload(buf)
  api.nvim_set_current_buf(buf)
  local first = open(root .. '/alias')
  choose(first, root .. '/alias/old/nested/file')
  local win = api.nvim_get_current_win()
  vim.cmd.tabnew()
  local second = open(root .. '/real')
  choose(second, root .. '/real/old'); answer = 'new'; key('r')
  local expected = root .. '/alias/new/nested/file'
  wait_for(function()
    local row = first.rows[api.nvim_win_get_cursor(win)[1]]
    return row and row.path == expected
  end, 'renamed folder lost the selection through an alias')
  assert(first.current == expected and first.markers[expected] == 'open')
end)

test('closed trees remember pin and expansion paths across a rename from another tab', function(root)
  write(root .. '/old/nested/file', 'kept\n')
  local original = api.nvim_get_current_tabpage()
  local view = open(root .. '/old')
  choose(view, root .. '/old/nested'); key('l'); key('P'); key('q')
  vim.cmd.tabnew()
  local other = open(root)
  choose(other, root .. '/old'); answer = 'new'; key('r')
  api.nvim_set_current_tabpage(original)
  view = assert(explorer.open())
  assert(view.root == root .. '/new' and explorer.status().pinned)
  choose(view, root .. '/new/nested/file')
end)

print(string.format('\n%d explorer action tests passed', passed))
vim.cmd(failed > 0 and 'cquit 1' or 'qa!')
